#!/bin/sh
# Driver: Database-backed delta index (PostgreSQL / MySQL) for SyncFilesystemDeltas.sh

connect_to_remote_postgres_script="${HOME}/utilities/remote/ConnectToRemotePostgres.sh"
connect_to_remote_my_sql_script="${HOME}/utilities/remote/ConnectToRemoteMySQL.sh"

db_types="$("${extract_config_script}" 'DATABASE_INSTALLATION_TYPE' 2>/dev/null):$("${extract_config_script}" 'DATABASE_DBaaS_INSTALLATION_TYPE' 2>/dev/null)"
case "${db_types}" in
	*Postgres*|*postgres*) execute_ops_sql() { "${connect_to_remote_postgres_script}" "${1}"; } ;;
	*)                     execute_ops_sql() { "${connect_to_remote_my_sql_script}" "${1}"; } ;;
esac

index_get_max_id() {
	execute_ops_sql "SELECT COALESCE(MAX(id), 0) FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}';" 2>/dev/null | "${TR}" -d '[:space:]'
}

index_fetch_pending() {
	since_id="${1}"; out_file="${2}"
	execute_ops_sql "SELECT id, source_node, op_type, s3_key, COALESCE(sha256, '') FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}' AND id > ${since_id} ORDER BY id ASC;" > "${out_file}"
}

index_publish_delta() {
	op_type="${1}"; s3_key="${2}"; pkg_sha="${3}"; epoch_ts="${4}"
	execute_ops_sql "INSERT INTO adt_ops.adt_filesystem_delta_index (bucket_type, source_node, op_type, s3_key, sha256, created_epoch) VALUES ('${bucket_type}', '${local_hostname}', '${op_type}', '${s3_key}', '${pkg_sha}', ${epoch_ts});" >/dev/null
}

index_housekeep() {
	cutoff_ep="${1}"
	execute_ops_sql "SELECT s3_key FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}' AND created_epoch < ${cutoff_ep};" 2>/dev/null | \
	while IFS= read -r expired_key
	do
		[ -n "${expired_key}" ] && "${delete_from_datastore_script}" "${bucket_type}" "${expired_key}" "distributed" "${webroot_dir}" || true
	done
	execute_ops_sql "DELETE FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}' AND created_epoch < ${cutoff_ep};" >/dev/null || true
}

index_reset() {
	execute_ops_sql "DELETE FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}';" >/dev/null || true
}
