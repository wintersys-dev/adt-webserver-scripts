#!/bin/sh
#: Name:        SyncWebrootDeltas.sh
#: Purpose:     Captures local webroot deltas via rsync, uploads archives to S3,
#:              indexes them atomically in adt_ops by hostname, and replays peer deltas.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SyncWebrootDeltas.sh <sync|housekeep> "<webroot_dir>" [bucket_type]
#:              SyncWebrootDeltas.sh [-h|--help]
###################################################################################
# License Agreement:
# This file is part of The Wintersys Agile Deployment Toolkit.
# The Agile Deployment Toolkit is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
# The Agile Deployment Toolkit is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
# You should have received a copy of the GNU General Public License
# along with The Agile Deployment Toolkit.  If not, see <http://gnu.org>.
############################################################################
set -e
if [ ! -r /home/homedir.dat ]
then
	"${ECHO}" "Error: /home/homedir.dat missing" >&2
	exit 1
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
manage_task_lock_script="${HOME}/utilities/remote/ManageTaskLock.sh"
list_from_datastore_script="${datastore_ops_dir}/ListFromDatastore.sh"
connect_to_remote_postgres_script="${HOME}/utilities/remote/ConnectToRemotePostgres.sh"
connect_to_remote_my_sql_script="${HOME}/utilities/remote/ConnectToRemoteMySQL.sh"
delete_from_datastore_script="${datastore_ops_dir}/DeleteFromDatastore.sh"
mount_datastore_script="${datastore_ops_dir}/MountDatastore.sh"
get_from_datastore_script="${datastore_ops_dir}/GetFromDatastore.sh"
put_to_datastore_script="${datastore_ops_dir}/PutToDatastore.sh"

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

export HOME

operation_mode="${1}"
webroot_dir="${2%/}"
bucket_type="${3:-webroot-sync}"

if [ -z "${operation_mode}" ] || [ -z "${webroot_dir}" ]
then
	"${ECHO}" "Usage: $0 <sync|housekeep> <webroot_dir> [bucket_type]" >&2
	exit 1
fi

shadow_webroot_dir="${webroot_dir}1"
local_hostname="$(${HOSTNAME})"
datastore_ops_dir="${HOME}/services/datastore/operations"
extract_config_script="${extract_config_value_script}"
task_lock_script="${manage_task_lock_script}"

sync_runtime_dir="${HOME}/runtime/filesystem_sync/${bucket_type}"
outgoing_staging_dir="${sync_runtime_dir}/outgoing"
incoming_staging_dir="${sync_runtime_dir}/incoming"
last_applied_id_file="${sync_runtime_dir}/.last_applied_id"
install_verified_marker="${sync_runtime_dir}/.installed_ok"
"${MKDIR}" -p "${outgoing_staging_dir}" "${incoming_staging_dir}"

if [ ! -f "${install_verified_marker}" ]
then
	install_flag_exists="$("${list_from_datastore_script}" "config" "INSTALLED_SUCCESSFULLY")"
	[ -z "${install_flag_exists}" ] && exit 0
	"${TOUCH}" "${install_verified_marker}"
fi

database_install_type="$("${extract_config_script}" 'DATABASE_INSTALLATION_TYPE' 2>/dev/null || true)"
dbaas_install_type="$("${extract_config_script}" 'DATABASE_DBaaS_INSTALLATION_TYPE' 2>/dev/null || true)"
database_engine="mysql"
case "${database_install_type}:${dbaas_install_type}" in
	*Postgres*|*postgres*) database_engine="postgres" ;;
esac

execute_ops_sql() {
	sql_query="${1}"
	if [ "${database_engine}" = "postgres" ]
	then
		"${connect_to_remote_postgres_script}" "${sql_query}"
	else
		"${connect_to_remote_my_sql_script}" "${sql_query}"
	fi
}

# Housekeeping mode: prune deltas older than 2 months (60 days = 5184000 seconds)
if [ "${operation_mode}" = "housekeep" ]
then
	housekeep_lock_name="fs-idx-housekeep-${bucket_type}"
	if "${task_lock_script}" acquire "${housekeep_lock_name}" 120
	then
		retention_cutoff_epoch="$(( $(${DATE} +%s) - 5184000 ))"
		expired_s3_keys="$(execute_ops_sql "SELECT s3_key FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}' AND created_epoch < ${retention_cutoff_epoch};" || true)"
		for expired_key in ${expired_s3_keys}
		do
			[ -n "${expired_key}" ] && "${delete_from_datastore_script}" "${bucket_type}" "${expired_key}" "distributed" "${webroot_dir}" || true
		done
		execute_ops_sql "DELETE FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}' AND created_epoch < ${retention_cutoff_epoch};" >/dev/null || true
		"${task_lock_script}" release "${housekeep_lock_name}" || true
	fi
	exit 0
fi

node_sync_lock_name="fs-idx-sync-${local_hostname}-${bucket_type}"
"${task_lock_script}" acquire "${node_sync_lock_name}" 180 || exit 0
trap '"${task_lock_script}" release "${node_sync_lock_name}" || true' EXIT INT TERM

bucket_mounted_marker="${sync_runtime_dir}/.bucket_mounted"
if [ ! -f "${bucket_mounted_marker}" ]
then
	bucket_specifier="$(${ECHO} "${webroot_dir}" | ${SED} 's:/:-:g')"
	if ! "${list_from_datastore_script}" "${bucket_type}" "" "${webroot_dir}" >/dev/null 2>&1
	then
		"${mount_datastore_script}" "${bucket_type}" "distributed" "${bucket_specifier}"
	fi
	"${TOUCH}" "${bucket_mounted_marker}"
fi

# STEP 1: Download and replay ordered peer deltas with id > last_applied_delta_id
last_applied_delta_id="0"
[ -f "${last_applied_id_file}" ] && last_applied_delta_id="$(${CAT} "${last_applied_id_file}" 2>/dev/null || ${ECHO} "0")"
case "${last_applied_delta_id}" in ''|*[!0-9]*) last_applied_delta_id="0" ;; esac

pending_deltas_file="${sync_runtime_dir}/.pending_rows.$$"
execute_ops_sql "SELECT id, source_node, op_type, s3_key FROM adt_ops.adt_filesystem_delta_index WHERE bucket_type='${bucket_type}' AND id > ${last_applied_delta_id} ORDER BY id ASC;" > "${pending_deltas_file}"

if [ -s "${pending_deltas_file}" ]
then
	tab_delimiter="$(${PRINTF} '\t')"
	while IFS="${tab_delimiter}" read -r delta_id origin_hostname delta_op_type datastore_key
	do
		[ -z "${delta_id}" ] && continue
		if [ "${origin_hostname}" != "${local_hostname}" ]
		then
			downloaded_package="${incoming_staging_dir}/$(${BASENAME} "${datastore_key}")"
			"${get_from_datastore_script}" "${bucket_type}" "${datastore_key}" "${incoming_staging_dir}" "${webroot_dir}"
			if [ ! -f "${downloaded_package}" ]
			then
				"${RM}" -f "${pending_deltas_file}"
				exit 1
			fi

			if [ "${delta_op_type}" = "DEL" ]
			then
				while IFS= read -r deleted_target
				do
					[ -z "${deleted_target}" ] && continue
					case "${deleted_target}" in
						DIR:*)
							target_dir_path="${deleted_target#DIR:}"
							target_dir_path="${target_dir_path%/}"
							relative_dir_path="${target_dir_path#${webroot_dir}/}"
							case "${target_dir_path}" in
							"${webroot_dir}"/*)
								[ -d "${target_dir_path}" ] && [ ! -L "${target_dir_path}" ] && "${RM}" -rf "${target_dir_path}"
								[ -d "${shadow_webroot_dir}/${relative_dir_path}" ] && "${RM}" -rf "${shadow_webroot_dir}/${relative_dir_path}"
								;;
						esac
						;;
						"${webroot_dir}"/*)
							relative_file_path="${deleted_target#${webroot_dir}/}"
							if [ -L "${deleted_target}" ] || [ -f "${deleted_target}" ]
							then
								"${RM}" -f "${deleted_target}" "${shadow_webroot_dir}/${relative_file_path}"
							fi
							;;
					esac
				done < "${downloaded_package}"
				"${FIND}" "${webroot_dir}" "${shadow_webroot_dir}" -mindepth 1 -type d -empty -delete 2>/dev/null || true
			elif [ "${delta_op_type}" = "ADD" ]
			then
				"${TAR}" -xzf "${downloaded_package}" -C / --no-same-owner --owner=www-data --group=www-data
				"${CHOWN}" -R -h www-data:www-data "${webroot_dir}" 2>/dev/null || true
				"${FIND}" "${webroot_dir}" -mindepth 1 -type d -exec "${CHMOD}" 755 {} + 2>/dev/null || true
				"${FIND}" "${webroot_dir}" -mindepth 1 -type f ! -name "*.sh" -exec "${CHMOD}" 644 {} + 2>/dev/null || true

				# Mirror ONLY the paths contained in the peer archive into shadow_webroot_dir
				if [ -d "${shadow_webroot_dir}" ]
				then
					webroot_prefix="${webroot_dir#/}/"
					"${TAR}" -tzf "${downloaded_package}" | while IFS= read -r archive_entry
					do
						archive_entry="${archive_entry#/}"
						archive_entry="${archive_entry%/}"
						case "${archive_entry}" in
							"${webroot_prefix}"*)
								rel_entry="${archive_entry#${webroot_prefix}}"
								[ -z "${rel_entry}" ] && continue
								live_p="${webroot_dir}/${rel_entry}"
								shd_p="${shadow_webroot_dir}/${rel_entry}"
								if [ -d "${live_p}" ] && [ ! -L "${live_p}" ]
								then
									"${MKDIR}" -p "${shd_p}"
									"${CHMOD}" --reference="${live_p}" "${shd_p}" 2>/dev/null || "${CHMOD}" 755 "${shd_p}" 2>/dev/null || true
									"${CHOWN}" -h www-data:www-data "${shd_p}" 2>/dev/null || true
								elif [ -L "${live_p}" ] || [ -f "${live_p}" ]
								then
									"${MKDIR}" -p "$(${DIRNAME} "${shd_p}")"
									"${CP}" -P -p "${live_p}" "${shd_p}"
									"${CHOWN}" -h www-data:www-data "${shd_p}" 2>/dev/null || true
								fi
								;;
						esac
					done
				fi
			fi
			"${RM}" -f "${downloaded_package}"
		fi
		"${ECHO}" "${delta_id}" > "${last_applied_id_file}"
	done < "${pending_deltas_file}"
fi
"${RM}" -f "${pending_deltas_file}"

# STEP 2: Diff local webroot against shadow tree, publish delta, and commit shadow update on success
rsync_exclude_list="${outgoing_staging_dir}/.excludes.$$"
: > "${rsync_exclude_list}"
[ -f "${outgoing_staging_dir}/exclusion_list.dat" ] && "${CAT}" "${outgoing_staging_dir}/exclusion_list.dat" >> "${rsync_exclude_list}"

mounted_directories="$("${extract_config_script}" 'DIRECTORIES_TO_MOUNT' 2>/dev/null | "${TR}" ':' ' ' || true)"
for mounted_path in ${mounted_directories}
do
	[ -z "${mounted_path}" ] && continue
	relative_mount_path="${mounted_path#${webroot_dir}/}"
	relative_mount_path="${relative_mount_path#/}"
	relative_mount_path="${relative_mount_path%/}"
	[ -n "${relative_mount_path}" ] && "${ECHO}" "/${relative_mount_path}/" >> "${rsync_exclude_list}"
done

if [ ! -d "${shadow_webroot_dir}" ]
then
	"${MKDIR}" -p "${shadow_webroot_dir}"
	"${RSYNC}" -a --exclude-from="${rsync_exclude_list}" "${webroot_dir}/" "${shadow_webroot_dir}/"
	"${RM}" -f "${rsync_exclude_list}"
	exit 0
fi

current_epoch="$(${DATE} +%s)"
settle_cutoff_epoch="$((current_epoch - 1))"
random_suffix="$(${SHUF} -i1000-9999 -n1)"
staged_add_rel_list="${outgoing_staging_dir}/add.${local_hostname}.${current_epoch}.${random_suffix}.rel"
staged_add_tar_list="${outgoing_staging_dir}/add.${local_hostname}.${current_epoch}.${random_suffix}.list"
staged_add_archive="${outgoing_staging_dir}/add.${local_hostname}.${current_epoch}.${random_suffix}.tar.gz"
staged_del_rel_list="${outgoing_staging_dir}/del.${local_hostname}.${current_epoch}.${random_suffix}.rel"
staged_del_manifest="${outgoing_staging_dir}/del.${local_hostname}.${current_epoch}.${random_suffix}.log"
: > "${staged_add_rel_list}"
: > "${staged_add_tar_list}"
: > "${staged_del_rel_list}"
: > "${staged_del_manifest}"

# Stage added or modified items (skipping files modified within the last 1 second to avoid torn writes)
"${RSYNC}" -ri --checksum --exclude-from="${rsync_exclude_list}" "${webroot_dir}/" "${shadow_webroot_dir}/" | \
"${AWK}" '/^(>f|>L|cd)/ { $1=""; sub(/^ /, ""); print }' | \
while IFS= read -r relative_item_path
do
	relative_item_path="${relative_item_path%/}"
	[ -z "${relative_item_path}" ] && continue
	live_item_path="${webroot_dir}/${relative_item_path}"

	if [ -f "${live_item_path}" ] && [ ! -L "${live_item_path}" ]
	then
		item_mtime="$(${STAT} -c %Y "${live_item_path}" 2>/dev/null || ${ECHO} "0")"
		[ "${item_mtime}" -ge "${settle_cutoff_epoch}" ] && continue
	fi

	if [ -L "${live_item_path}" ] || [ -f "${live_item_path}" ] || [ -d "${live_item_path}" ]
	then
		"${ECHO}" "${relative_item_path}" >> "${staged_add_rel_list}"
		"${ECHO}" "${live_item_path}" >> "${staged_add_tar_list}"
	fi
done

# Stage deleted items without modifying shadow_webroot_dir yet
"${RSYNC}" -ri --dry-run --ignore-existing --exclude-from="${rsync_exclude_list}" "${shadow_webroot_dir}/" "${webroot_dir}/" | \
"${AWK}" '/^(>f|>L|cd)/ { $1=""; sub(/^ /, ""); print }' | \
while IFS= read -r relative_item_path
do
	relative_item_path="${relative_item_path%/}"
	[ -z "${relative_item_path}" ] && continue
	live_item_path="${webroot_dir}/${relative_item_path}"
	shadow_item_path="${shadow_webroot_dir}/${relative_item_path}"

	if [ ! -e "${live_item_path}" ] && [ ! -L "${live_item_path}" ]
	then
		"${ECHO}" "${relative_item_path}" >> "${staged_del_rel_list}"
		if [ -d "${shadow_item_path}" ] && [ ! -L "${shadow_item_path}" ]
		then
			"${ECHO}" "DIR:${live_item_path}" >> "${staged_del_manifest}"
		else
			"${ECHO}" "${live_item_path}" >> "${staged_del_manifest}"
		fi
	fi
done
"${RM}" -f "${rsync_exclude_list}"

# Publish DEL delta and only prune shadow_webroot_dir if both S3 upload and DB INSERT succeed
if [ -s "${staged_del_manifest}" ]
then
	datastore_del_key="filesystem-sync/${bucket_type}/$(${BASENAME} "${staged_del_manifest}")"
	insert_del_sql="INSERT INTO adt_ops.adt_filesystem_delta_index"
	insert_del_sql="${insert_del_sql} (bucket_type, source_node, op_type, s3_key, created_epoch)"
	insert_del_sql="${insert_del_sql} VALUES ('${bucket_type}', '${local_hostname}', 'DEL', '${datastore_del_key}', ${current_epoch});"

	if "${put_to_datastore_script}" "${bucket_type}" "${staged_del_manifest}" \
	"filesystem-sync/${bucket_type}/" "distributed" "no" "${webroot_dir}" && \
	execute_ops_sql "${insert_del_sql}" >/dev/null
	then
		while IFS= read -r relative_item_path
		do
			[ -z "${relative_item_path}" ] && continue
			shadow_item_path="${shadow_webroot_dir}/${relative_item_path}"
			if [ -d "${shadow_item_path}" ] && [ ! -L "${shadow_item_path}" ]
			then
				"${RM}" -rf "${shadow_item_path}"
			else
				"${RM}" -f "${shadow_item_path}"
			fi
		done < "${staged_del_rel_list}"
	fi
fi

# Publish ADD delta and only mirror into shadow_webroot_dir if both S3 upload and DB INSERT succeed
if [ -s "${staged_add_tar_list}" ]
then
	"${TAR}" --no-recursion -czf "${staged_add_archive}" -T "${staged_add_tar_list}"
	datastore_add_key="filesystem-sync/${bucket_type}/$(${BASENAME} "${staged_add_archive}")"
	insert_add_sql="INSERT INTO adt_ops.adt_filesystem_delta_index"
	insert_add_sql="${insert_add_sql} (bucket_type, source_node, op_type, s3_key, created_epoch)"
	insert_add_sql="${insert_add_sql} VALUES ('${bucket_type}', '${local_hostname}', 'ADD', '${datastore_add_key}', ${current_epoch});"

	if "${put_to_datastore_script}" "${bucket_type}" "${staged_add_archive}" \
	"filesystem-sync/${bucket_type}/" "distributed" "no" "${webroot_dir}" && \
	execute_ops_sql "${insert_add_sql}" >/dev/null
	then
		while IFS= read -r relative_item_path
		do
			[ -z "${relative_item_path}" ] && continue
			live_item_path="${webroot_dir}/${relative_item_path}"
			shadow_item_path="${shadow_webroot_dir}/${relative_item_path}"
			if [ -d "${live_item_path}" ] && [ ! -L "${live_item_path}" ]
			then
				"${MKDIR}" -p "${shadow_item_path}"
				"${CHMOD}" --reference="${live_item_path}" "${shadow_item_path}" 2>/dev/null || "${CHMOD}" 755 "${shadow_item_path}" 2>/dev/null || true
				"${CHOWN}" -h www-data:www-data "${shadow_item_path}" 2>/dev/null || true
			elif [ -L "${live_item_path}" ] || [ -f "${live_item_path}" ]
			then
				"${MKDIR}" -p "$(${DIRNAME} "${shadow_item_path}")"
				"${CP}" -P -p "${live_item_path}" "${shadow_item_path}"
				"${CHOWN}" -h www-data:www-data "${shadow_item_path}" 2>/dev/null || true
			fi
		done < "${staged_add_rel_list}"
	fi
fi

"${RM}" -f "${staged_add_rel_list}" "${staged_add_tar_list}" "${staged_add_archive}" "${staged_del_rel_list}" "${staged_del_manifest}"

exit 0
