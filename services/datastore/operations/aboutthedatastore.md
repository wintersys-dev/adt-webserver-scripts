# Wintersys Agile Deployment Toolkit — S3 Datastore Subsystem (`services/datastore`)

## Overview
The **Datastore Subsystem** provides a unified, cloud-agnostic S3 object-storage abstraction layer across all Wintersys ADT nodes. It decouples application scripts from specific S3 CLI backends (`s5cmd`, `s3cmd`, or `rclone`) and supports multi-endpoint replication, bucket namespace resolution, and a local stale-if-error cache for configuration objects.

---

## Architecture (3-Tier Design)

1. **Public Operations API (`services/datastore/operations/*.sh`):**
   High-level entry points (`MountDatastore.sh`, `PutToDatastore.sh`, `GetFromDatastore.sh`, `ListFromDatastore.sh`, `MoveDatastoreObject.sh`, `DeleteFromDatastore.sh`) called by toolkit scripts. They resolve target bucket names, check the local cache, and fan out commands across one (`local`) or all (`distributed`) configured S3 endpoints.
2. **Namespace & Caching Layer (`ResolveBucketName.sh` & `DatastoreCache.sh`):**
   * `ResolveBucketName.sh` translates logical bucket classifications (`config`, `ssl`, `asset`, `backup-db`, etc.) into deterministic, environment-scoped S3 bucket names.
   * `DatastoreCache.sh` maintains a local TTL cache (`${HOME}/runtime/datastore_cache`) strictly for the `config` bucket, with **stale-if-error** fallback if an S3 endpoint is temporarily unreachable.
3. **Backend Execution Drivers (`operations/{s5cmd,s3cmd,rclone}/Perform*.sh`):**
   Tool-specific drivers selected automatically via `DATASTORETOOL` in build styles. Every driver wraps S3 CLI calls in a 5-attempt exponential/fixed retry loop (`retry_command`, 3s interval) and logs failures to `${HOME}/runtime/logs/datastore/`.

---

## Core Operations Reference

### 1. `MountDatastore.sh`
Verifies that a target S3 bucket exists and provisions it if missing. Uses a local marker cache (`.mounted_<bucket>_<mode>`) to skip redundant network round-trips once mounted on a node.

* **Usage:**
  ```sh
  MountDatastore.sh <bucket_type> <mode> [additional_specifier]
  ```
* **Parameters:**
  * `<bucket_type>`: Logical bucket class (e.g., `config`, `ssl`, `asset`, `backup-db`, `backup-webroot`).
  * `<mode>`: `local` (primary S3 endpoint `1` only) or `distributed` (parallel execution across all `S3ACCESSKEY` endpoints).
  * `[additional_specifier]`: Optional suffix (e.g., `hourly`, `daily`, or explicit bucket name in `ad-hoc` mode).
* **Example:**
  ```sh
  "\${HOME}/services/datastore/operations/MountDatastore.sh" "config" "distributed"
  ```

---

### 2. `PutToDatastore.sh`
Uploads a local file—or creates and uploads an empty virtual state marker if the local file does not exist—to S3, updates the local `config` cache, and optionally deletes the local source file.

* **Usage:**
  ```sh
  PutToDatastore.sh <bucket_type> <file_to_put> <place_to_put> <mode> <delete> [additional_specifier]
  ```
* **Parameters:**
  * `<bucket_type>`: Target bucket classification.
  * `<file_to_put>`: Local file path, or a virtual marker filename (auto-created in `${HOME}/runtime/datastore_workarea/`).
  * `<place_to_put>`: Destination prefix inside the bucket (use `root` for bucket root).
  * `<mode>`: `local` or `distributed`.
  * `<delete>`: `yes` (delete local source file after upload) or `no` (keep local file).
  * `[additional_specifier]`: Optional bucket suffix.
* **Examples:**
  ```sh
  # Upload a virtual state marker to bucket root across all endpoints
  "\${HOME}/services/datastore/operations/PutToDatastore.sh" "config" "INSTALLED_SUCCESSFULLY" "root" "distributed" "yes"

  # Upload a database backup archive to the hourly backup bucket
  "\${HOME}/services/datastore/operations/PutToDatastore.sh" "backup-db" "/tmp/db.sql.gz" "root" "local" "yes" "hourly"
  ```

---

### 3. `GetFromDatastore.sh`
Retrieves an object from S3 to a local directory or file path. For `config` bucket objects downloaded to a directory, serves fresh cached copies immediately and falls back to expired cached copies (`stale-get`) if S3 fails.

* **Usage:**
  ```sh
  GetFromDatastore.sh <bucket_type> <file_to_get> <destination> [additional_specifier]
  ```
* **Parameters:**
  * `<bucket_type>`: Source bucket classification.
  * `<file_to_get>`: Object key/path inside the bucket.
  * `<destination>`: Local target directory or file path (defaults to `.`).
  * `[additional_specifier]`: Optional bucket suffix.
* **Example:**
  ```sh
  "\${HOME}/services/datastore/operations/GetFromDatastore.sh" "ssl" "fullchain.pem" "/etc/ssl/live"
  ```

---

### 4. `ListFromDatastore.sh`
Lists object basenames under a given bucket prefix. Caches non-empty `config` listings (so polling loops waiting for boot/install markers still check S3 live while empty) and supports `stale-list` fallback on S3 errors.

* **Usage:**
  ```sh
  ListFromDatastore.sh <bucket_type> <file_to_list> [additional_specifier]
  ```
* **Parameters:**
  * `<bucket_type>`: Target bucket classification.
  * `<file_to_list>`: Prefix path to inspect (pass `root` to list the bucket root).
  * `[additional_specifier]`: Optional bucket suffix.
* **Example:**
  ```sh
  "\${HOME}/services/datastore/operations/ListFromDatastore.sh" "config" "webserverip/*"
  ```

---

### 5. `MoveDatastoreObject.sh`
Performs server-side object relocation or renaming within S3 without downloading the payload locally.

* **Usage:**
  ```sh
  MoveDatastoreObject.sh <bucket_type> <original_object> <new_object> <mode> [additional_specifier]
  ```
* **Example:**
  ```sh
  "\${HOME}/services/datastore/operations/MoveDatastoreObject.sh" "backup-db" "latest.sql.gz" "archive-01.sql.gz" "local" "daily"
  ```

---

### 6. `DeleteFromDatastore.sh`
Purges an object (or recursively purges a prefix when the key ends with `root`) from S3 and invalidates matching entries in `DatastoreCache.sh`.

* **Usage:**
  ```sh
  DeleteFromDatastore.sh <bucket_type> <file_to_delete> <mode> [additional_specifier]
  ```
* **Example:**
  ```sh
  "\${HOME}/services/datastore/operations/DeleteFromDatastore.sh" "config" "webserverip/10.0.0.5" "distributed"
  ```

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
