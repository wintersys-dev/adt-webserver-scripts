#!/bin/sh
#: Name:        FilesystemsSyncingController.sh
#: Purpose:     Orchestrates historical recovery, synchronous rsync outgoing deltas, incoming delta syncs, and S3 housekeeping.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       FilesystemsSyncingController.sh "<target_directory>" "<bucket_type>"
#:              FilesystemsSyncingController.sh [-h|--help]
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
	"${ECHO}" "Error: Application root configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

list_from_datastore_script="${datastore_ops}/ListFromDatastore.sh"
manage_task_lock_script="${HOME}/utilities/remote/ManageTaskLock.sh"
mount_datastore_script="${datastore_ops}/MountDatastore.sh"
process_incoming_historical_filesystem_updates_script="${filesync_dir}/ProcessIncomingHistoricalFilesystemUpdates.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
process_outgoing_filesystem_updates_script="${filesync_dir}/ProcessOutgoingFilesystemUpdates.sh"
process_incoming_filesystem_updates_script="${filesync_dir}/ProcessIncomingFilesystemUpdates.sh"
housekeep_additions_syncing_script="${filesync_dir}/HousekeepAdditionsSyncing.sh"
housekeep_deletions_syncing_script="${filesync_dir}/HousekeepDeletionsSyncing.sh"

target_directory="${1}"
bucket_type="${2}"

if [ -z "${target_directory}" ] || [ -z "${bucket_type}" ]
then
	"${ECHO}" "Usage: $0 <target_directory> <bucket_type>" >&2
	exit 1
fi

datastore_ops="${HOME}/services/datastore/operations"

if [ -z "$("${list_from_datastore_script}" "config" "INSTALLED_SUCCESSFULLY")" ]
then
	exit 0
fi

sync_base="${HOME}/runtime/filesystem_sync"
sync_dir="${sync_base}/${bucket_type}"
filesync_dir="${HOME}/services/datastore/filesystems-sync"
lock_script="${manage_task_lock_script}"
node_id="$(${HOSTNAME})"

for dir in \
"${sync_dir}/outgoing/additions" \
"${sync_dir}/outgoing/deletions" \
"${sync_dir}/incoming/additions/processed" \
"${sync_dir}/incoming/deletions/processed" \
"${sync_dir}/historical/incoming/additions/processed" \
"${sync_dir}/historical/incoming/deletions/processed" \
"${sync_base}/audit"
do
	[ -d "${dir}" ] || "${MKDIR}" -p "${dir}"
done

node_lock="fs-sync-node-${node_id}-${bucket_type}"
node_lock_held="0"

cleanup_node_lock() {
	rc=$?
	[ "${node_lock_held}" = "1" ] && "${lock_script}" release "${node_lock}" || true
	exit "${rc}"
}
trap cleanup_node_lock EXIT INT TERM

if ! "${lock_script}" acquire "${node_lock}" 180
then
	exit 0
fi
node_lock_held="1"

historical="0"
prev_marker="$(${LS} "${sync_base}"/PREVIOUSEXECUTIONTIME:* 2>/dev/null | ${HEAD} -n 1 || true)"

if [ -z "${prev_marker}" ]
then
	historical="1"
else
	previous="$(${ECHO} "${prev_marker}" | ${AWK} -F':' '{print $NF}')"
	current="$(${DATE} +%s)"
	[ "$((current - previous))" -gt 60 ] && historical="1"
	"${RM}" -f "${sync_base}"/PREVIOUSEXECUTIONTIME:*
fi

"${TOUCH}" "${sync_base}/PREVIOUSEXECUTIONTIME:$(${DATE} +%s)"

bucket_specifier="$(${ECHO} "${target_directory}" | ${SED} 's:/:-:g')"
"${mount_datastore_script}" "${bucket_type}" "distributed" "${bucket_specifier}"

if [ "${historical}" = "1" ]
then
	"${process_incoming_historical_filesystem_updates_script}" "${target_directory}" "${bucket_type}"
fi

# Verify all configured DIRECTORIES_TO_MOUNT under target_directory are mounted before running outgoing rsync diff
mounts_ready="1"
dirs_to_mount="$("${extract_config_value_script}" 'DIRECTORIES_TO_MOUNT' 2>/dev/null | "${TR}" ':' ' ' || true)"

for raw_dir in ${dirs_to_mount}
do
	[ -z "${raw_dir}" ] && continue
	case "${raw_dir}" in
		/*) full_mount_path="${raw_dir%/}" ;;
		*)  full_mount_path="${target_directory}/${raw_dir#/}"
		full_mount_path="${full_mount_path%/}" ;;
	esac

	case "${full_mount_path}" in
		"${target_directory}"/*)
			if ! "${AWK}" -v m="${full_mount_path}" '$2 == m { found=1 } END { exit !found }' /proc/mounts
			then
				mounts_ready="0"
				break
			fi
			;;
	esac
done

if [ "${mounts_ready}" = "1" ]
then
	"${process_outgoing_filesystem_updates_script}" "${target_directory}" "${bucket_type}"
fi

if [ "${historical}" = "0" ]
then
	"${process_incoming_filesystem_updates_script}" "${target_directory}" "${bucket_type}"
fi

housekeep_lock="fs-sync-housekeep-${bucket_type}"
if "${lock_script}" acquire "${housekeep_lock}" 120
then
	"${housekeep_additions_syncing_script}" "${target_directory}" "${bucket_type}" || true
	"${housekeep_deletions_syncing_script}" "${target_directory}" "${bucket_type}" || true
	"${lock_script}" release "${housekeep_lock}" || true
fi

exit 0
