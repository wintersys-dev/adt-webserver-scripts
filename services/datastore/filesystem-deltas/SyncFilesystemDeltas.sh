#!/bin/sh
#: Name:        SyncFilesystemDeltas.sh
#: Purpose:     Captures local webroot deltas via rsync, uploads archives to S3,
#:              indexes them via pluggable drivers (db|s3) with SHA-256 verification, and replays peer deltas.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     2.0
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

driver_script="${HOME}/providerscripts/webserver/drivers/delta_index_${index_backend}.sh"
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
