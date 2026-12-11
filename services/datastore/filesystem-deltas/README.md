# Multi-Node Webroot Synchronization (`SyncFilesystemDeltas.sh`)

## Overview
In a multi-server or autoscaled deployment, keeping `/var/www/html` synchronized across every webserver—including across different geographic regions—is traditionally solved using heavy network filesystems (such as NFS, GlusterFS, or Ceph) or persistent background daemons (`lsyncd`, `Syncthing`). Those tools consume significant RAM, add complex failure modes, and slow down PHP applications.

The **Wintersys Agile Deployment Toolkit (ADT)** takes a lightweight, zero-daemon approach using **POSIX shell scripts, S3 object storage, and a monotonic delta index**:

1. **Global Ordering via a Lightweight Index (`db` or `s3` driver):** Every file addition, modification, or deletion is assigned a sequential ID (`1, 2, 3...`). Every webserver replays changes in that exact order, eliminating clock-skew bugs across regions.
2. **Local-Speed Bulk Transfers via Distributed S3:** Changed files are bundled into small `.tar.gz` archives and replicated across regional S3 buckets (`distributed` mode), allowing webservers in any region to download updates from their nearest local S3 endpoint.
3. **Zero Background Daemons:** A lightweight cron loop runs every few seconds using `flock` to prevent overlapping executions, consuming virtually zero RAM when idle.

---

## Architecture & Directory Layout

```text
services/datastore/filesystem-deltas/
├── SyncFilesystemDeltas.sh          # Core sync engine (diff, archive, verify, replay)
└── drivers/
    ├── delta_index_db.sh            # Database index driver (PostgreSQL / MySQL via adt_ops)
    └── delta_index_s3.sh            # S3 manifest index driver (fallback when no DB is used)
```

* **`SyncFilesystemDeltas.sh`:** Handles local change detection, tarball creation, SHA-256 verification, replay of peer changes, and file permission enforcement.
* **Pluggable Index Drivers (`db` | `s3`):** Decouples *how changes are tracked* from *how files are moved*.
  * **`db` driver (Recommended):** Stores delta metadata in the `adt_filesystem_delta_index` table inside `adt_ops` for fast, atomic queries.
  * **`s3` driver:** Stores delta metadata in a locked `index.manifest` file in S3 for deployments that do not run a database.

---

## Database Table Schema (`adt_ops`)

When using the `db` driver, delta metadata is stored in the `adt_filesystem_delta_index` table inside the `adt_ops` operational database:

```sql
CREATE TABLE IF NOT EXISTS adt_filesystem_delta_index (
    id            BIGSERIAL PRIMARY KEY,
    bucket_type   TEXT NOT NULL,
    source_node   TEXT NOT NULL,
    op_type       VARCHAR(8) NOT NULL,
    s3_key        TEXT NOT NULL,
    sha256        VARCHAR(64),
    created_epoch BIGINT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_adt_fs_delta_bucket_id
    ON adt_filesystem_delta_index (bucket_type, id);

CREATE INDEX IF NOT EXISTS idx_adt_fs_delta_created_epoch
    ON adt_filesystem_delta_index (bucket_type, created_epoch);
```

* **`id`:** Monotonically increasing sequence number ensuring strict causal ordering across all webservers regardless of system clock differences.
* **`bucket_type`:** Isolates sync streams when multiple directories or buckets are synced independently (default: `webroot-sync`).
* **`source_node`:** Hostname of the webserver that originated the delta (so nodes do not replay their own changes unless `.reinstalled` is set).
* **`op_type`:** Either `ADD` (new or modified files archived in `.tar.gz`) or `DEL` (deleted file/directory paths recorded in `.del.log`).
* **`s3_key` & `sha256`:** Object path in S3 and its SHA-256 checksum for integrity verification before extraction or deletion.
* **`created_epoch`:** Unix timestamp used by `housekeep` mode to prune expired deltas.

---

## How a Sync Cycle Works

Each webserver maintains a local **shadow directory** (`/var/www/html1`) representing the last known synchronized state of `/var/www/html`, along with a local watermark file (`.last_applied_id`) tracking the highest delta ID it has applied.

Every few seconds, `SyncFilesystemDeltas.sh` runs two steps:

### Step 1: Replay Changes From Peer Webservers
1. **Check for New Deltas:** Queries the active driver (`db` or `s3`) for any delta IDs higher than the local `.last_applied_id`.
2. **Download With Retry:** Downloads each pending delta package from the local regional S3 bucket (retrying up to 3 times if S3 propagation is still completing).
3. **Verify Integrity (SHA-256):** Computes the SHA-256 checksum of the downloaded file and compares it against the recorded hash in the index before touching the webroot.
4. **Apply Changes Safely:**
   * **`ADD` Deltas:** Extracts modified/new files into `/var/www/html` and mirrors them into `/var/www/html1`.
   * **`DEL` Deltas:** Reads the deletion manifest and removes deleted files and directories from both `/var/www/html` and `/var/www/html1` in fast batches (`xargs -0`).
5. **Enforce Permissions & Advance Watermark:** Runs `EnforcePermissions.sh webroot-only` if any peer files were applied, then updates `.last_applied_id`.

### Step 2: Detect & Publish Local Changes
1. **Single-Pass Diff:** Runs a single `rsync --dry-run --delete` pass comparing `/var/www/html` against `/var/www/html1` (ignoring volatile directories listed in `exclusion_list.dat` and `DIRECTORIES_TO_MOUNT`).
2. **Publish Deletions (`DEL`):** If files or directories were deleted locally, writes their paths to a `.del.log` manifest, uploads it to S3, records the `DEL` entry in the index, and removes them from `/var/www/html1`.
3. **Publish Additions & Edits (`ADD`):** Packs any new or modified files into a `.tar.gz` archive, uploads it to S3, records the `ADD` entry (with its SHA-256 hash) in the index, and updates `/var/www/html1`.
4. **Atomic Rollback on Error:** If updating the database or S3 manifest fails after uploading an archive, the script immediately deletes the orphaned S3 archive so the index and bucket never drift out of sync.

---

## Multi-Region & Autoscaling Behavior

* **New Autoscaled Webservers:** When a brand-new server boots, its `.last_applied_id` starts at `0`. On its first run, Step 1 replays all active deltas in order to bring its webroot up to date, and Step 2 initializes its `/var/www/html1` shadow baseline.
* **Offline or Rebooting Servers:** Because state lives in `adt_ops` and S3 rather than in memory on a primary server, any server that reboots or temporarily loses connectivity automatically catches up from its last recorded `.last_applied_id` as soon as it comes back online.
* **Multi-Region Clusters:** Webservers in different regions query the same global `adt_ops` index while uploading and downloading tarballs via regionally replicated S3 buckets (`distributed` mode).

---

## Operational Commands

### Standard Sync (Called by Cron)
```bash
SyncFilesystemDeltas.sh db sync '/var/www/html' 'webroot-sync'
```

### Daily Housekeeping (Prune Old Deltas)
Removes delta archives from S3 and index rows older than the retention period (default: `60` days):
```bash
SyncFilesystemDeltas.sh db housekeep '/var/www/html' 'webroot-sync' 60
```

### Single-Node Recovery (`heal`)
If a single webserver ever drifts out of sync or gets stuck on a missing delta, copy `/var/www/html` from a healthy peer and run `heal` on the affected node to re-align its shadow directory and fast-forward its watermark without interrupting the rest of the cluster:
```bash
SyncFilesystemDeltas.sh db heal '/var/www/html' 'webroot-sync'
```

### Full Cluster Reset (`reset`)
Wipes all delta archives from S3, clears the index for the bucket, and rebuilds the shadow baseline from scratch across nodes:
```bash
SyncFilesystemDeltas.sh db reset '/var/www/html' 'webroot-sync'
```

---

## Best Practices & Caveats
* **Exclude Volatile Cache & Session Folders:** Keep `cache/`, `tmp/`, `logs/`, and session directories in `exclusion_list.dat` so temporary PHP cache churn does not generate unnecessary S3 traffic.
* **Use Load Balancer Sticky Sessions:** Because sync runs asynchronously every few seconds (~3–5s), enabling sticky sessions on your load balancer ensures a user uploading media or installing a CMS plugin hits the same server during immediate follow-up requests.
* **Do Not Edit `/var/www/html1` Manually:** Treat the shadow directory strictly as internal state managed by `SyncFilesystemDeltas.sh`.
