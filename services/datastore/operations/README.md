# Wintersys Agile Deployment Toolkit — S3 Datastore Subsystem (`services/datastore`)

## Known Trade-Offs & Proactive Mitigations

Choosing S3-compatible object storage as a universal control bus trades sub-second in-memory coordination for zero operational overhead and multi-cloud portability. Rather than ignoring those constraints, the Wintersys ADT proactively engineers around every one of them:

| Architectural Trade-Off | Real-World Impact | Proactive Mitigation in Wintersys ADT |
| :--- | :--- | :--- |
| **Object-Storage Latency & API Request Volume** | S3 `LIST` and `GET` calls take hundreds of milliseconds and incur per-request billing if polled aggressively by a large fleet. | **`DatastoreCache.sh`** serves repeat `config` lookups directly from local disk using key-aware TTLs (30s for dynamic IPs, 60s for general config, 3600s for SSL certs, permanent for `INSTALLED_SUCCESSFULLY`), while **`s5cmd`** eliminates CLI startup overhead. |
| **No Native Atomic Locking in S3** | Standard S3 object writes cannot guarantee atomic mutual exclusion across concurrent nodes without race conditions. | Critical concurrency control (such as scheduled backups) is explicitly delegated to **`ManageTaskLock.sh`**, which enforces atomic database-level mutexes (`ON CONFLICT` / `ON DUPLICATE KEY UPDATE`) in `adt_ops.adt_task_locks`. |
| **Transient S3 Endpoint Outages** | Regional network blips or object-storage rate limits can temporarily interrupt remote reads and writes. | Every backend driver (`s5cmd`, `s3cmd`, `rclone`) wraps calls in a **5-attempt retry loop** (`retry_command`), and `DatastoreCache.sh` provides **`stale-get` / `stale-list` fallback** so nodes keep operating safely using their last known good state. |
| **Multi-Region Fan-Out Consistency** | Parallel uploads in `distributed` mode replicate across regions simultaneously without a heavy two-phase commit lock. | Background worker processes track exit codes independently and fail fast if any regional endpoint rejects a write, while read operations stay pinned to the local regional endpoint (`count=1`) for low latency. |
| **Cache Propagation Delay vs. Freshness** | Local TTL caching means a newly added or terminated node IP can take up to 30 seconds to propagate across peers. | Write and delete operations (`PutToDatastore.sh`, `DeleteFromDatastore.sh`) automatically invalidate local cache entries, and any script can bypass the cache on demand via **`DATASTORE_NO_CACHE=1`** or **`DatastoreCache.sh flush`**. |
| **Global S3 Bucket Naming Collisions** | On providers with flat global bucket namespaces (e.g., AWS S3), deterministic bucket names derived from `WEBSITEURL` could collide across accounts. | **`ResolveBucketName.sh`** supports custom `[additional_specifier]` suffixes and an **`ad-hoc`** override mode so operators can assign any globally unique bucket name without modifying toolkit code. |


## Overview
The **Datastore Subsystem** provides a unified, cloud-agnostic S3 object-storage abstraction layer across all Wintersys ADT nodes. It decouples application and provisioning scripts from specific S3 CLI tools (`s5cmd`, `s3cmd`, or `rclone`) while providing multi-endpoint replication, deterministic bucket resolution, and a local stale-if-error cache.

---

## Design Philosophy: Why It Works This Way

### 1. S3 as the Universal Control Bus
Most deployment frameworks rely on brittle point-to-point SSH chains, custom message queues, or vendor-locked orchestration tools to coordinate servers. The Wintersys ADT takes a simpler, more resilient approach: **S3-compatible object storage acts as the single source of truth, state coordinator, and backup vault for the entire fleet.**

* **Stateless, Self-Discovering Nodes:** Servers do not need hardcoded IP lists or service-discovery daemons. When a webserver boots, it writes its own IP marker to the `config` bucket (`PutToDatastore.sh`); when a reverse proxy, autoscaler, or build machine needs the live fleet roster, it reads those markers (`ListFromDatastore.sh`).
* **Tool-Agnostic Abstraction:** Toolkit scripts never call `s5cmd`, `s3cmd`, or `rclone` directly. They call clean verbs (`PutToDatastore.sh`, `GetFromDatastore.sh`, `ListFromDatastore.sh`), letting you swap the underlying S3 engine across your entire fleet with a single build-style setting.
* **Resilient by Default:** Every backend driver wraps S3 calls in a 5-attempt retry loop (`retry_command`), and `DatastoreCache.sh` provides **stale-if-error** protection—meaning if an S3 endpoint is temporarily unreachable, nodes fall back to their last known good `config` state instead of failing.

### 2. How It Enables Multi-Region Deployments
Because `MountDatastore.sh`, `PutToDatastore.sh`, `MoveDatastoreObject.sh`, and `DeleteFromDatastore.sh` support both **`local`** and **`distributed`** execution modes, multi-region replication is built directly into the storage layer:

* **Multi-Endpoint Fan-Out (`distributed` mode):** When multiple pipe-delimited S3 endpoints are configured (`S3ACCESSKEY="key1|key2|key3"` across different regions or cloud providers), `distributed` mode spawns parallel background workers that replicate state markers, certificates, or backups to **every region simultaneously**.
* **Regional Read Locality (`local` mode):** Reads (`GetFromDatastore.sh` and `ListFromDatastore.sh`) hit the node's primary regional endpoint (`count=1`) and serve repeat lookups from `DatastoreCache.sh` on disk—keeping latency low and cross-region egress costs near zero.
* **Zero-Friction Regional Failover & Expansion:** Because every region's object store maintains an identical mirror of the `config`, `ssl`, `asset`, and `backup-*` buckets, spinning up a fleet in a second region—or failing over during a regional outage—requires zero manual state migration.

### 3. Why Developers Like Working With It
* **Zero Vendor Lock-In:** Works identically on AWS S3, Linode Object Storage, DigitalOcean Spaces, Vultr Object Storage, Exoscale SOS, Cloudflare R2, or self-hosted MinIO—and can replicate across multiple different cloud providers at once.
* **No Control-Plane Infrastructure to Babysit:** No Consul cluster, etcd ring, or Terraform state backend to maintain. If your S3 bucket is online, your coordination layer is online.
* **Trivial to Inspect & Debug:** Every active server IP, SSL certificate, lock status, and backup archive is a plain object in S3 that you can inspect directly.
* **Pure POSIX Portability:** Written in clean `#!/bin/sh` with zero heavy runtime dependencies, running identically on minimal Debian and Ubuntu cloud images out of the box.
---

## 3-Tier Subsystem Architecture

* **Tier 1 — Public Operations API (`services/datastore/operations/*.sh`):** `MountDatastore.sh`, `PutToDatastore.sh`, `GetFromDatastore.sh`, `ListFromDatastore.sh`, `MoveDatastoreObject.sh`, and `DeleteFromDatastore.sh`.
* **Tier 2 — Namespace & Cache Layer:** `ResolveBucketName.sh` (deterministic bucket naming) and `DatastoreCache.sh` (local TTL + stale-if-error cache).
* **Tier 3 — Backend Execution Drivers:** `operations/s5cmd/Perform*`, `operations/s3cmd/Perform*`, and `operations/rclone/Perform*`.

---

## Core Operations Reference

### 1. `MountDatastore.sh`
Verifies that a target S3 bucket exists and creates it if missing. Uses a local marker cache (`.mounted_<bucket>_<mode>`) to skip redundant network round-trips once mounted on a node.

* **Usage:** `MountDatastore.sh <bucket_type> <mode> [additional_specifier]`
* **Parameters:**
  * `<bucket_type>`: Logical bucket class (`config`, `ssl`, `asset`, `backup-db`, `backup-webroot`, etc.).
  * `<mode>`: `local` (primary S3 endpoint `1` only) or `distributed` (parallel execution across all `S3ACCESSKEY` endpoints).
  * `[additional_specifier]`: Optional suffix (e.g., `hourly`, `daily`, or explicit bucket name in `ad-hoc` mode).
* **Example:**
  `"${HOME}/services/datastore/operations/MountDatastore.sh" "config" "distributed"`

### 2. `PutToDatastore.sh`
Uploads a local file—or creates and uploads an empty virtual state marker if the local file does not exist—to S3, updates the local `config` cache, and optionally deletes the local source file.

* **Usage:** `PutToDatastore.sh <bucket_type> <file_to_put> <place_to_put> <mode> <delete> [additional_specifier]`
* **Parameters:**
  * `<bucket_type>`: Target bucket classification.
  * `<file_to_put>`: Local file path, or a virtual marker filename (auto-created in `${HOME}/runtime/datastore_workarea/`).
  * `<place_to_put>`: Destination prefix inside the bucket (use `root` for bucket root).
  * `<mode>`: `local` or `distributed`.
  * `<delete>`: `yes` (delete local source file after upload) or `no` (keep local file).
  * `[additional_specifier]`: Optional bucket suffix.
* **Examples:**
  * Virtual state marker: `"${HOME}/services/datastore/operations/PutToDatastore.sh" "config" "INSTALLED_SUCCESSFULLY" "root" "distributed" "yes"`
  * Database archive: `"${HOME}/services/datastore/operations/PutToDatastore.sh" "backup-db" "/tmp/db.sql.gz" "root" "local" "yes" "hourly"`
### 3. `GetFromDatastore.sh`
Retrieves an object from S3 to a local directory or file path. For `config` bucket objects downloaded to a directory, serves fresh cached copies immediately and falls back to expired cached copies (`stale-get`) if S3 fails.

* **Usage:** `GetFromDatastore.sh <bucket_type> <file_to_get> <destination> [additional_specifier]`
* **Parameters:**
  * `<bucket_type>`: Source bucket classification.
  * `<file_to_get>`: Object key/path inside the bucket.
  * `<destination>`: Local target directory or file path (defaults to `.`).
  * `[additional_specifier]`: Optional bucket suffix.
* **Example:** `"${HOME}/services/datastore/operations/GetFromDatastore.sh" "ssl" "fullchain.pem" "/etc/ssl/live"`

### 4. `ListFromDatastore.sh`
Lists object basenames under a given bucket prefix. Caches non-empty `config` listings (so polling loops waiting for boot/install markers still check S3 live while empty) and supports `stale-list` fallback on S3 errors.

* **Usage:** `ListFromDatastore.sh <bucket_type> <file_to_list> [additional_specifier]`
* **Parameters:**
  * `<bucket_type>`: Target bucket classification.
  * `<file_to_list>`: Prefix path to inspect (pass `root` to list the bucket root).
  * `[additional_specifier]`: Optional bucket suffix.
* **Example:** `"${HOME}/services/datastore/operations/ListFromDatastore.sh" "config" "webserverip/*"`

### 5. `MoveDatastoreObject.sh`
Performs server-side object relocation or renaming within S3 without downloading the payload locally.

* **Usage:** `MoveDatastoreObject.sh <bucket_type> <original_object> <new_object> <mode> [additional_specifier]`
* **Example:** `"${HOME}/services/datastore/operations/MoveDatastoreObject.sh" "backup-db" "latest.sql.gz" "archive-01.sql.gz" "local" "daily"`

### 6. `DeleteFromDatastore.sh`
Purges an object (or recursively purges a prefix when the key ends with `root`) from S3 and invalidates matching entries in `DatastoreCache.sh`.

* **Usage:** `DeleteFromDatastore.sh <bucket_type> <file_to_delete> <mode> [additional_specifier]`
* **Example:** `"${HOME}/services/datastore/operations/DeleteFromDatastore.sh" "config" "webserverip/10.0.0.5" "distributed"`
---

## Supporting Utilities

### `ResolveBucketName.sh`
Maps logical bucket types to physical S3 bucket names derived from `WEBSITEURL`, `DNSCHOICE`, `SSLGENERATIONSERVICE`, and `SERVERUSER`:

| `<bucket_type>` | Resolved S3 Bucket Naming Pattern |
| :--- | :--- |
| `config` | `adt-<website-url>-config-<specifier\|4char-user>` |
| `ssl` | `adt-<website-url>-<dns>-<lets\|zero>-ssl` |
| `asset` | `<website-url>-assets-<specifier>` |
| `backup-db` | `adt-<website-url>-db-<specifier>` |
| `backup-webroot` / `scaling` | `adt-<website-url>-<specifier>` |
| `dbaas` | `adt-<website-url>-<dns>-dbaas` |
| `wire-guard` | `adt-<website-url>-wireguard` |
| `ad-hoc` | `<additional_specifier>` (passed through verbatim) |

### `DatastoreCache.sh`
Local filesystem cache (`${HOME}/runtime/datastore_cache/config/<specifier>/`) with key-aware TTLs:

* `INSTALLED_SUCCESSFULLY`: `0` (permanent until explicit invalidation or `flush`)
* `ssl/*`: `3600` seconds (1 hour)
* `*ip/*` or `*ips/*`: `30` seconds
* All other `config` keys: `60` seconds
* **Bypass fresh cache reads:** Export `DATASTORE_NO_CACHE=1`.
* **Clear entire cache:** Run `DatastoreCache.sh flush`.

---

## Backend Driver Configuration Profiles
Each driver reads endpoint credentials (`endpoint`/`host_base`, access key, secret key) indexed by `<count>` (`1`..`N`) from `/root/`:

| `DATASTORETOOL` | Driver Directory | Profile Path Format |
| :--- | :--- | :--- |
| `s5cmd` | `operations/s5cmd/` | `/root/.s5cfg-<count>` |
| `s3cmd` | `operations/s3cmd/` | `/root/.s3cfg-<count>` |
| `rclone` | `operations/rclone/` | `/root/.config/rclone/rclone.conf-<count>` |

