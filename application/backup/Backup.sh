#!/bin/sh
#: Name:        Backup.sh
#: Purpose:     Synchronizes the active webroot, embeds the sync delta cursor,
#:              strips excluded paths, archives it, and uploads to the datastore.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       Backup.sh "<periodicity>" ["build-machine"|"none"] [max_archives]
#:              Backup.sh [-h|--help]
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
####################################################################################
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

	export HOME
else
	echo "Application root configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
get_ip_script="${HOME}/utilities/processing/GetIP.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
manage_task_lock_script="${HOME}/utilities/remote/ManageTaskLock.sh"
verify_backup_present_script="${HOME}/application/backup/VerifyBackupPresent.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
sync_webroot_deltas_script="${HOME}/services/datastore/filesystems-sync/SyncWebrootDeltas.sh"

if [ -z "${1}" ]
then
	"${ECHO}" "Error: This script needs to be run with the <build periodicity> parameter." >&2
	"${ECHO}" "Usage: $0 <hourly|daily|weekly|monthly|bimonthly|shutdown|manual> [build-machine|none] [max_archives]" >&2
	exit 1
fi

if [ -z "$("${list_from_datastore_script}" "config" "INSTALLED_SUCCESSFULLY")" ]
then
	exit 0
fi

if [ ! -f "${HOME}/runtime/WEBSERVER_READY" ]
then
	exit 0
fi

machine_ip="$("${get_ip_script}")"

log_dir="${HOME}/logs/backup"
if [ ! -d "${log_dir}" ]
then
	"${MKDIR}" -p "${log_dir}"
fi

timestamp="$(${DATE} +%Y%m%d%H%M%S)"
log_file="backup_out_${timestamp}"
err_file="backup_err_${timestamp}"

"${ECHO}" "Log file is at: ${log_dir}/${log_file} on machine with ip address ${machine_ip}"
"${ECHO}" "Error file is at: ${log_dir}/${err_file} on machine with ip address ${machine_ip}"

exec 1>>"${log_dir}/${log_file}"
exec 2>>"${log_dir}/${err_file}"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
WEBSITE_NAME="$(${ECHO} "${WEBSITE_URL}" | ${AWK} -F'.' '{print $2}')"
WEBSITE_SUBDOMAIN="$(${ECHO} "${WEBSITE_URL}" | ${AWK} -F'.' '{print $1}')"
ROOT_DOMAIN="$(${ECHO} "${WEBSITE_URL}" | ${AWK} -F'.' '{$1=""}1' | "${SED}" -e 's/^ //g' -e 's/ /./g')"

WEBSITE_DISPLAY_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME' | "${SED}" 's/_/ /g')"
WEBSITE_DISPLAY_NAME_UPPER="$(${ECHO} "${WEBSITE_DISPLAY_NAME}" | ${TR} '[:lower:]' '[:upper:]')"
WEBSITE_DISPLAY_NAME_LOWER="$(${ECHO} "${WEBSITE_DISPLAY_NAME}" | ${TR} '[:upper:]' '[:lower:]')"

CLOUDHOST="$("${extract_config_value_script}" 'CLOUDHOST')"
MULTI_REGION="$("${extract_config_value_script}" 'MULTIREGION')"
PRIMARY_REGION="$("${extract_config_value_script}" 'PRIMARYREGION')"

provider_id=""
if [ "${MULTI_REGION}" = "1" ] && [ "${PRIMARY_REGION}" = "0" ]
then
	provider_id="-${CLOUDHOST}"
fi

period="$(${ECHO} "${1}" | ${TR} '[:upper:]' '[:lower:]')"
build_machine=""
max_archives=""

case "${2}" in
	build-machine)
		build_machine="build-machine"
		max_archives="${3}"
		;;
	none|'')
		build_machine=""
		max_archives="${3}"
		;;
	*[!0-9]*)
		"${ECHO}" "Error: Invalid second parameter (${2}). Expected 'build-machine', 'none', or numeric max_archives." >&2
		exit 1
		;;
	*)
		build_machine=""
		max_archives="${2}"
		;;
esac

if [ -z "${max_archives}" ]
then
	max_archives="$("${extract_config_value_script}" 'MAXARCHIVES' 2>/dev/null || true)"
fi
[ -z "${max_archives}" ] && max_archives="5"

case "${max_archives}" in
	''|*[!0-9]*)
		"${ECHO}" "Error: max_archives (${max_archives}) must be a non-negative integer." >&2
		exit 1
		;;
esac

case "${period}" in
	hourly|daily|weekly|monthly|bimonthly|shutdown|manual) ;;
	*)
		"${ECHO}" "Error: Invalid periodicity (${period}) passed to backup script." >&2
		exit 1
		;;
esac

bucket_suffix="${period}${provider_id}"
datastore_ops="${HOME}/services/datastore/operations"

mount_datastore_script="${datastore_ops}/MountDatastore.sh"
list_from_datastore_script_2="${datastore_ops}/ListFromDatastore.sh"
move_datastore_object_script="${datastore_ops}/MoveDatastoreObject.sh"
put_to_datastore_script="${datastore_ops}/PutToDatastore.sh"
delete_from_datastore_script="${datastore_ops}/DeleteFromDatastore.sh"

#lock_script="${manage_task_lock_script}"
lock_name="webroot-backup-${bucket_suffix}"
lock_ttl="120"
lock_held="0"
heartbeat_pid=""

cleanup_lock() {
	rc=$?
	[ -n "${heartbeat_pid}" ] && "${KILL}" "${heartbeat_pid}" 2>/dev/null || true
	[ "${lock_held}" = "1" ] && "${manage_task_lock_script}" release "${lock_name}" || true
	exit "${rc}"
}
trap cleanup_lock EXIT INT TERM

if [ "${build_machine}" != "build-machine" ]
then
	if ! "${manage_task_lock_script}" acquire "${lock_name}" "${lock_ttl}"
	then
		"${ECHO}" "Backup lock (${lock_name}) is currently held by another node; skipping."
		exit 0
	fi
	lock_held="1"

	(
	while "${SLEEP}" 60
	do
		"${manage_task_lock_script}" renew "${lock_name}" "${lock_ttl}" || exit 1
	done
	) &
	heartbeat_pid=$!
fi
"${mount_datastore_script}" "backup-webroot" "distributed" "${bucket_suffix}"

backup_dir="${HOME}/backuparea"
if [ -d "${backup_dir}" ]
then
	"${RM}" -rf "${backup_dir}"
fi

"${MKDIR}" -p "${backup_dir}"
cd "${backup_dir}"

# Capture the active delta sync cursor immediately before snapshotting /var/www/html
delta_id_src="${HOME}/runtime/filesystem_sync/webroot-sync/.last_applied_id"
captured_delta_id="0"
if [ -r "${delta_id_src}" ]
then
	captured_delta_id="$(${CAT} "${delta_id_src}" 2>/dev/null || ${ECHO} "0")"
fi
case "${captured_delta_id}" in ''|*[!0-9]*) captured_delta_id="0" ;; esac

"${RSYNC}" -av /var/www/html/ "${backup_dir}/"

# Remove configured paths excluded from backup in runtime/application.dat
app_dat="${HOME}/runtime/application.dat"
if [ -r "${app_dat}" ]
then
	sub_directory="$(${GREP} '^WEBROOT_DIRECTORY:' "${app_dat}" | "${SED}" -e 's/^WEBROOT_DIRECTORY://g' -e 's;^/var/www/html/;;' -e 's;^/var/www/html$;;' || true)"
	exclude_list="$(${GREP} '^EXCLUDE_FROM_BACKUP:' "${app_dat}" | "${SED}" -e 's/^EXCLUDE_FROM_BACKUP://g' -e 's/:/ /g' || true)"

	if [ -n "${exclude_list}" ]
	then
		for excluded in ${exclude_list}
		do
			if [ -n "${sub_directory}" ]
			then
				target_exclude="${backup_dir}/${sub_directory}/${excluded}"
			else
				target_exclude="${backup_dir}/${excluded}"
			fi

			if [ -e "${target_exclude}" ] || [ -L "${target_exclude}" ]
			then
				"${RM}" -rf "${target_exclude}"
			fi
		done
	fi
fi

# Add integrity verification marker and delta sync cursor to staged webroot
"${TOUCH}" "${backup_dir}/XXXXXX-DO_NOT_REMOVE"
"${ECHO}" "${captured_delta_id}" > "${backup_dir}/.adt_last_applied_id"

livebackup_dir="${HOME}/livebackup"
if [ ! -d "${livebackup_dir}" ]
then
	"${MKDIR}" -p "${livebackup_dir}"
else
	"${RM}" -rf "${livebackup_dir:?}/"*
fi

backup_start_epoch="$(${DATE} +%s)"
backup_file="applicationsourcecode.tar.gz"
archive_path="${livebackup_dir}/${backup_file}"

"${TAR}" -czf "${archive_path}" -C "${backup_dir}" .

if [ ! -f "${archive_path}" ]
then
	"${ECHO}" "Error: Backup file ${archive_path} was not successfully generated." >&2
	exit 1
fi
existing_files="$("${list_from_datastore_script_2}" "backup-webroot" "${backup_file}" "${bucket_suffix}" | ${AWK} -F'/' '{print $NF}' | "${TR}" -d ' \r' || true)"
if "${ECHO}" "${existing_files}" | "${GREP}" -qx "${backup_file}"
then
	archive_target="${backup_file}.ARCHIVE.$(${DATE} +%Y%m%d%H%M%S)"
	"${move_datastore_object_script}" "backup-webroot" "${backup_file}" "${archive_target}" "distributed" "${bucket_suffix}"
fi

"${SYSTEMD_INHIBIT}" --why="Persisting sourcecode to datastore" \
"${put_to_datastore_script}" "backup-webroot" "${archive_path}" \
"root" "distributed" "no" "${bucket_suffix}"
"${RM}" -rf "${livebackup_dir}"

archive_list="$("${list_from_datastore_script_2}" "backup-webroot" "${backup_file}" "${bucket_suffix}" | ${AWK} -F'/' '{print $NF}' | "${TR}" -d ' \r' | "${GREP}" "^${backup_file}\.ARCHIVE\." | "${SORT}" -r || true)"

archive_count="0"
for old_archive in ${archive_list}
do
	archive_count="$((archive_count + 1))"
	if [ "${archive_count}" -gt "${max_archives}" ]
	then
		"${ECHO}" "Pruning old archive (${archive_count} > ${max_archives}): ${old_archive}"
		"${delete_from_datastore_script}" "backup-webroot" "${old_archive}" "distributed" "${bucket_suffix}"
	fi
done

"${verify_backup_present_script}" "${period}"

cd "${HOME}"
if [ -d "${backup_dir}" ]
then
	"${RM}" -rf "${backup_dir}"
fi

if [ "$("${check_config_value_script}" SYNCWEBROOTS:1)" = "1" ]
then
	"${sync_webroot_deltas_script}" housekeep "/var/www/html" "webroot-sync"
fi

exit 0
