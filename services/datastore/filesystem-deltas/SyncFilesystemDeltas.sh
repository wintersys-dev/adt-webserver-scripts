#!/bin/sh
#: Name:        SyncFilesystemDeltas.sh
#: Purpose:     Captures local webroot deltas via rsync, uploads archives to S3,
#:              indexes them via pluggable drivers (db|s3) with SHA-256 verification, and replays peer deltas.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SyncFilesystemDeltas.sh <db|s3> <sync|housekeep|reset> "<webroot_dir>" [bucket_type] [retention_days]
#:              SyncFilesystemDeltas.sh [-h|--help]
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
# along with The Wintersys Agile Deployment Toolkit.  If not, see <http://gnu.org>.
############################################################################
set -e
if [ -r /home/homedir.dat ]
then
	HOME="$(cat /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

	if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
	then
		"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
		exit 0
	fi
elif [ -r /home/buildhome.dat ]
then
	HOME="$(${CAT} /home/buildhome.dat)"
else
	"${ECHO}" "Error: Neither /home/homedir.dat nor /home/buildhome.dat found" >&2
	exit 1
fi

index_backend="${1}"
operation_mode="${2}"
webroot_dir="${3%/}"
bucket_type="${4:-webroot-sync}"
retention_days="${5:-60}"
case "${retention_days}" in ''|*[!0-9]*|0) retention_days="60" ;; esac

if [ -z "${index_backend}" ] || [ -z "${operation_mode}" ] || [ -z "${webroot_dir}" ]
then
	"${ECHO}" "Usage: \"${0}\" <db|s3> <sync|housekeep|reset> \"<webroot_dir>\" [bucket_type] [retention_days]" >&2
	exit 1
fi

driver_script="${HOME}/services/datastore/filesystem-deltas/drivers/delta_index_${index_backend}.sh"
if [ ! -r "${driver_script}" ]
then
	"${ECHO}" "Error: Unknown or unreadable index driver '${index_backend}' (${driver_script})" >&2
	exit 1
fi

extract_config_script="${HOME}/utilities/config/ExtractConfigValue.sh"
task_lock_script="${HOME}/utilities/remote/ManageTaskLock.sh"
enforce_perms_script="${HOME}/security/EnforcePermissions.sh"

shadow_webroot_dir="${webroot_dir}1"
local_hostname="$(${HOSTNAME})"
datastore_ops_dir="${HOME}/services/datastore/operations"

list_from_datastore_script="${datastore_ops_dir}/ListFromDatastore.sh"
mount_datastore_script="${datastore_ops_dir}/MountDatastore.sh"
get_from_datastore_script="${datastore_ops_dir}/GetFromDatastore.sh"
delete_from_datastore_script="${datastore_ops_dir}/DeleteFromDatastore.sh"
put_to_datastore_script="${datastore_ops_dir}/PutToDatastore.sh"

sync_runtime_dir="${HOME}/runtime/filesystem_sync_${index_backend}/${bucket_type}"
outgoing_staging_dir="${sync_runtime_dir}/outgoing"
incoming_staging_dir="${sync_runtime_dir}/incoming"
last_applied_id_file="${sync_runtime_dir}/.last_applied_id"
install_verified_marker="${sync_runtime_dir}/.installed_ok"
"${MKDIR}" -p "${outgoing_staging_dir}" "${incoming_staging_dir}"

compute_sha256() { "${SHA256SUM}" "${1}" | "${AWK}" '{print $1}'; }

acquire_dist_lock() {
	[ -x "${task_lock_script}" ] || return 0
	"${task_lock_script}" acquire "${1}" "${2}"
}

release_dist_lock() {
	[ -x "${task_lock_script}" ] || return 0
	"${task_lock_script}" release "${1}" >/dev/null 2>&1 || true
}

if [ ! -f "${install_verified_marker}" ]
then
	[ -z "$("${list_from_datastore_script}" "config" "INSTALLED_SUCCESSFULLY")" ] && exit 0
	"${TOUCH}" "${install_verified_marker}"
fi

mount_bucket() {
	[ -f "${sync_runtime_dir}/.bucket_mounted" ] && return 0
	bucket_specifier="$(${ECHO} "${webroot_dir}" | ${SED} 's:/:-:g')"
	"${list_from_datastore_script}" "${bucket_type}" "" "${webroot_dir}" >/dev/null 2>&1 || \
	"${mount_datastore_script}" "${bucket_type}" "distributed" "${bucket_specifier}" || return 1
	"${TOUCH}" "${sync_runtime_dir}/.bucket_mounted"
}

# Load active index driver (db or s3)
. "${driver_script}"

if [ "${operation_mode}" = "reset" ]
then
	acquire_dist_lock "fs-${index_backend}-reset-${bucket_type}" 120 || exit 0
	mount_bucket || true
	"${list_from_datastore_script}" "${bucket_type}" "filesystem-sync/${bucket_type}" "${webroot_dir}" 2>/dev/null | \
	while IFS= read -r obj_name
	do
		[ -n "${obj_name}" ] && "${delete_from_datastore_script}" "${bucket_type}" "filesystem-sync/${bucket_type}/${obj_name}" "distributed" "${webroot_dir}" || true
	done
	index_reset
	"${RM}" -rf "${shadow_webroot_dir}" "${last_applied_id_file}" "${sync_runtime_dir}/.reinstalled" "${sync_runtime_dir}/.bucket_mounted" "${outgoing_staging_dir}/"* "${incoming_staging_dir}/"* "${sync_runtime_dir}/.pending_rows."*
	release_dist_lock "fs-${index_backend}-reset-${bucket_type}"
	exit 0
fi

if [ "${operation_mode}" = "housekeep" ]
then
	acquire_dist_lock "fs-${index_backend}-housekeep-${bucket_type}" 120 || exit 0
	cutoff_epoch="$(( $(${DATE} +%s) - (retention_days * 86400) ))"
	index_housekeep "${cutoff_epoch}"
	"${FIND}" "${outgoing_staging_dir}" "${incoming_staging_dir}" -type f -mmin +60 -delete 2>/dev/null || true
	release_dist_lock "fs-${index_backend}-housekeep-${bucket_type}"
	exit 0
fi

if [ "${operation_mode}" = "heal" ]
then
	exec 9>"${sync_runtime_dir}/.sync.lock"
	"${FLOCK}" -n 9 || { "${ECHO}" "Sync currently busy, retry in a few seconds" >&2; exit 1; }
	latest_id="$(index_get_max_id)"
	case "${latest_id}" in ''|*[!0-9]*) latest_id="0" ;; esac
	"${ECHO}" "${latest_id}" > "${last_applied_id_file}"
	"${MKDIR}" -p "${shadow_webroot_dir}"
	"${RSYNC}" -a --delete "${webroot_dir}/" "${shadow_webroot_dir}/"
	"${ECHO}" "Node healed: watermark set to ${latest_id} and shadow webroot aligned."
	exit 0
fi

[ ! -f "${HOME}/runtime/WEBSERVER_READY" ] && exit 0

exec 9>"${sync_runtime_dir}/.sync.lock"
"${FLOCK}" -n 9 || exit 0

rsync_exclude_list="${outgoing_staging_dir}/.excludes.$$"
pending_deltas_file="${sync_runtime_dir}/.pending_rows.$$"
peer_tar_list="${incoming_staging_dir}/.tar_items.$$"
downloaded_package=""
staged_prefix=""
del_files_list=""
trap '/bin/rm -f "${rsync_exclude_list}" "${pending_deltas_file}" "${peer_tar_list}" "${downloaded_package}" "${del_files_list}" "${incoming_staging_dir}/index.manifest" "${outgoing_staging_dir}/index.manifest" ${staged_prefix:+"${staged_prefix}"*}' EXIT INT TERM

mount_bucket || exit 1

: > "${rsync_exclude_list}"
[ -f "${outgoing_staging_dir}/exclusion_list.dat" ] && "${CAT}" "${outgoing_staging_dir}/exclusion_list.dat" >> "${rsync_exclude_list}"
for mounted_path in $("${extract_config_script}" 'DIRECTORIES_TO_MOUNT' 2>/dev/null | "${TR}" ':' ' ')
do
	rel_mount="${mounted_path#${webroot_dir}/}"; rel_mount="${rel_mount#/}"; rel_mount="${rel_mount%/}"
	[ -n "${rel_mount}" ] && "${ECHO}" "/${rel_mount}/" >> "${rsync_exclude_list}"
done

# STEP 1: Replay ordered peer deltas
last_applied_delta_id="0"
[ -f "${last_applied_id_file}" ] && last_applied_delta_id="$(${CAT} "${last_applied_id_file}" 2>/dev/null || ${ECHO} "0")"
case "${last_applied_delta_id}" in ''|*[!0-9]*) last_applied_delta_id="0" ;; esac

max_index_id="$(index_get_max_id)"
case "${max_index_id}" in ''|*[!0-9]*) max_index_id="${last_applied_delta_id}" ;; esac
[ "${max_index_id}" -lt "${last_applied_delta_id}" ] && { last_applied_delta_id="0"; "${ECHO}" "0" > "${last_applied_id_file}"; }

index_fetch_pending "${last_applied_delta_id}" "${pending_deltas_file}"

if [ -s "${pending_deltas_file}" ]
then
	peer_delta_applied="0"
	tab_delimiter="$(${PRINTF} '\t')"

	force_replay_self="0"
	[ -f "${sync_runtime_dir}/.reinstalled" ] && force_replay_self="1"

	while IFS="${tab_delimiter}" read -r delta_id origin_hostname delta_op_type datastore_key expected_sha256
	do
		[ -z "${delta_id}" ] && continue
		if [ "${origin_hostname}" != "${local_hostname}" ] || [ "${force_replay_self}" = "1" ]
		then
			downloaded_package="${incoming_staging_dir}/$(${BASENAME} "${datastore_key}")"
			"${RM}" -f "${downloaded_package}"
			dl_attempt="0"
			while [ "${dl_attempt}" -lt 3 ]
			do
				"${get_from_datastore_script}" "${bucket_type}" "${datastore_key}" "${incoming_staging_dir}" "${webroot_dir}" >/dev/null 2>&1 || true
				[ -f "${downloaded_package}" ] && break
				dl_attempt="$(( dl_attempt + 1 ))"
				"${SLEEP}" 2
			done
			[ ! -f "${downloaded_package}" ] && { "${ECHO}" "Error: Failed to fetch ${datastore_key} after 3 attempts" >&2; exit 1; }

			if [ -n "${expected_sha256}" ] && [ "${expected_sha256}" != "NULL" ] && [ "$(compute_sha256 "${downloaded_package}")" != "${expected_sha256}" ]
			then
				"${ECHO}" "Error: SHA-256 mismatch on delta ${delta_id}" >&2
				exit 1
			fi

			if [ "${delta_op_type}" = "DEL" ]
			then
				del_files_list="${incoming_staging_dir}/.del_files.$$"
				: > "${del_files_list}"

				while IFS= read -r deleted_target
				do
					case "${deleted_target}" in
						DIR:"${webroot_dir}"/*)
							d_path="${deleted_target#DIR:}"; d_path="${d_path%/}"
							[ -d "${d_path}" ] && [ ! -L "${d_path}" ] && "${RM}" -rf "${d_path}"
							[ -d "${shadow_webroot_dir}/${d_path#${webroot_dir}/}" ] && "${RM}" -rf "${shadow_webroot_dir}/${d_path#${webroot_dir}/}" ;;
						"${webroot_dir}"/*)
							printf '%s\0%s\0' "${deleted_target}" "${shadow_webroot_dir}/${deleted_target#${webroot_dir}/}" >> "${del_files_list}" ;;
					esac
				done < "${downloaded_package}"

				if [ -s "${del_files_list}" ]
				then
					"${XARGS:-xargs}" -0 -r "${RM}" -f < "${del_files_list}"
				fi
				"${RM}" -f "${del_files_list}"
			elif [ "${delta_op_type}" = "ADD" ]
			then
				"${TAR}" -xzf "${downloaded_package}" -C / --no-same-owner --owner=www-data --group=www-data || exit 1
				if [ -d "${shadow_webroot_dir}" ]
				then
					"${TAR}" -tzf "${downloaded_package}" | "${SED}" "s|^${webroot_dir#/}/||; s|^/||" > "${peer_tar_list}"
					[ -s "${peer_tar_list}" ] && "${RSYNC}" -a --ignore-missing-args --exclude-from="${rsync_exclude_list}" --files-from="${peer_tar_list}" "${webroot_dir}/" "${shadow_webroot_dir}/"
				fi
			else
				exit 1
			fi
			"${RM}" -f "${downloaded_package}"
			peer_delta_applied="1"
		fi
		"${ECHO}" "${delta_id}" > "${last_applied_id_file}"
	done < "${pending_deltas_file}"

	[ "${peer_delta_applied}" = "1" ] && [ -x "${enforce_perms_script}" ] && "${enforce_perms_script}" "webroot-only"
fi
"${RM}" -f "${sync_runtime_dir}/.reinstalled"

# STEP 2: Capture & publish local deltas
if [ ! -d "${shadow_webroot_dir}" ]
then
	"${MKDIR}" -p "${shadow_webroot_dir}"
	"${RSYNC}" -a --exclude-from="${rsync_exclude_list}" "${webroot_dir}/" "${shadow_webroot_dir}/"
	exit 0
fi

current_epoch="$(${DATE} +%s)"
staged_prefix="${outgoing_staging_dir}/delta.${local_hostname}.${current_epoch}.$(${SHUF} -i1000-9999 -n1)"
staged_add_rel="${staged_prefix}.add.rel"
staged_add_tar="${staged_prefix}.add.tar.gz"
staged_del_raw="${staged_prefix}.del.raw"
staged_del_log="${staged_prefix}.del.log"
: > "${staged_add_rel}"; : > "${staged_del_raw}"; : > "${staged_del_log}"

# Single-pass rsync: captures additions, modifications, AND deletions in one tree walk
"${RSYNC}" -rli --dry-run --delete --exclude-from="${rsync_exclude_list}" "${webroot_dir}/" "${shadow_webroot_dir}/" | \
"${AWK}" -v add_out="${staged_add_rel}" -v del_out="${staged_del_raw}" '
	/^\*deleting / {
		path = substr($0, 13)
		sub(/\/$/, "", path)
		if (path != "") print path > del_out
		next
	}
	/^(>f|>L|cL|cd)/ {
		path = substr($0, 13)
		sub(/\/$/, "", path)
		if (path != "") print path > add_out
	}
'

# Collapse nested deletions into top-level directories and tag DIR: vs file
if [ -s "${staged_del_raw}" ]
then
	"${SORT}" "${staged_del_raw}" | \
	"${AWK}" 'NR == 1 { prev = $0 "/"; print; next } index($0, prev) != 1 { prev = $0 "/"; print }' | \
	while IFS= read -r rel_path
	do
		if [ -d "${shadow_webroot_dir}/${rel_path}" ] && [ ! -L "${shadow_webroot_dir}/${rel_path}" ]
		then
			"${ECHO}" "DIR:${webroot_dir}/${rel_path}" >> "${staged_del_log}"
		else
			"${ECHO}" "${webroot_dir}/${rel_path}" >> "${staged_del_log}"
		fi
	done
fi

publish_delta() {
	op_type="${1}"; pkg_file="${2}"
	pkg_sha="$(compute_sha256 "${pkg_file}")"
	s3_key="filesystem-sync/${bucket_type}/$(${BASENAME} "${pkg_file}")"
	[ -z "${pkg_sha}" ] && return 1
	"${put_to_datastore_script}" "${bucket_type}" "${pkg_file}" "filesystem-sync/${bucket_type}/" "distributed" "no" "${webroot_dir}" || return 1
	if ! index_publish_delta "${op_type}" "${s3_key}" "${pkg_sha}" "${current_epoch}"
	then
		"${delete_from_datastore_script}" "${bucket_type}" "${s3_key}" "distributed" "${webroot_dir}" >/dev/null 2>&1 || true
		return 1
	fi
	return 0
}

if [ -s "${staged_del_log}" ] && publish_delta "DEL" "${staged_del_log}"
then
	while IFS= read -r target_entry
	do
		case "${target_entry}" in
			DIR:*) "${RM}" -rf "${shadow_webroot_dir}/${target_entry#DIR:${webroot_dir}/}" ;;
			*)     "${RM}" -f  "${shadow_webroot_dir}/${target_entry#${webroot_dir}/}" ;;
		esac
	done < "${staged_del_log}"
fi

if [ -s "${staged_add_rel}" ]
then
	"${SED}" "s|^|${webroot_dir}/|" "${staged_add_rel}" > "${staged_add_rel}.full"
	if "${TAR}" --no-recursion --ignore-failed-read --verbatim-files-from -czf "${staged_add_tar}" -T "${staged_add_rel}.full" 2>/dev/null && [ -s "${staged_add_tar}" ]
	then
		publish_delta "ADD" "${staged_add_tar}" && \
		"${RSYNC}" -a --ignore-missing-args --files-from="${staged_add_rel}" "${webroot_dir}/" "${shadow_webroot_dir}/"
	fi
fi

exit 0

