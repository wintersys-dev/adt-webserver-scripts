#!/bin/sh
#: Name:        ProcessOutgoingFilesystemUpdates.sh
#: Purpose:     Detects local filesystem additions, modifications, symlinks, directories, and deletions via rsync state diffing and pushes deltas to S3.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ProcessOutgoingFilesystemUpdates.sh "<target_directory>" "<bucket_type>"
#:              ProcessOutgoingFilesystemUpdates.sh [-h|--help]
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

#set -x

if [ -r /home/homedir.dat ]
then
	HOME="$(cat /home/homedir.dat)"
	export HOME
else
	echo "Error: Application root configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

get_ip_script="${HOME}/utilities/processing/GetIP.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
put_to_datastore_script="${datastore_ops}/PutToDatastore.sh"

[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

target_directory="${1%/}"
bucket_type="${2}"

if [ -z "${target_directory}" ] || [ -z "${bucket_type}" ]
then
	"${ECHO}" "Usage: $0 <target_directory> <bucket_type>" >&2
	exit 1
fi

machine_ip="$("${get_ip_script}")"
processing_time="$("${DATE}" +%s)"
shadow_dir="${target_directory}1"
sync_out_dir="${HOME}/runtime/filesystem_sync/${bucket_type}/outgoing"
exclude_file="${sync_out_dir}/exclusion_list.dat"

# Build rsync exclusions from exclusion_list.dat and DIRECTORIES_TO_MOUNT
rsync_excludes="${sync_out_dir}/.rsync_excludes.$$"
: > "${rsync_excludes}"
trap '"${RM}" -f "${rsync_excludes}"' EXIT INT TERM

if [ -f "${exclude_file}" ]
then
	"${CAT}" "${exclude_file}" >> "${rsync_excludes}"
fi

dirs_to_mount="$("${extract_config_value_script}" 'DIRECTORIES_TO_MOUNT' 2>/dev/null | "${TR}" ':' ' ' || true)"
for raw_dir in ${dirs_to_mount}
do
	[ -z "${raw_dir}" ] && continue
	rel_mount="${raw_dir#${target_directory}/}"
	rel_mount="${rel_mount#/}"
	rel_mount="${rel_mount%/}"
	[ -n "${rel_mount}" ] && "${ECHO}" "/${rel_mount}/" >> "${rsync_excludes}"
done

exclude_arg="--exclude-from=${rsync_excludes}"

# On first run, initialize the shadow tree cleanly and exit
if [ ! -d "${shadow_dir}" ]
then
	"${MKDIR}" -p "${shadow_dir}"
	"${RSYNC}" -a "${exclude_arg}" "${target_directory}/" "${shadow_dir}/"
	exit 0
fi

additions_log="${sync_out_dir}/additions/additions.${machine_ip}-${processing_time}-.log"
additions_tar="${sync_out_dir}/additions/additions.${machine_ip}-${processing_time}-.tar.gz"
deletions_log="${sync_out_dir}/deletions/deletions.${machine_ip}-${processing_time}-.log"

: > "${additions_log}"

# Sync new/modified files (>f), symlinks (>L), and newly created directories (cd) to shadow tree
"${RSYNC}" -ri --checksum "${exclude_arg}" --exclude="webroot_sync_timestamp.del" "${target_directory}/" "${shadow_dir}/" | \
"${AWK}" '/^(>f|>L|cd)/ { $1=""; sub(/^ /, ""); print }' | \
while IFS= read -r rel_path
do
	rel_path="${rel_path%/}"
	[ -z "${rel_path}" ] && continue
	src_item="${target_directory}/${rel_path}"
	shd_item="${shadow_dir}/${rel_path}"

	if [ -L "${src_item}" ] || [ -f "${src_item}" ] || [ -d "${src_item}" ]
	then
		"${ECHO}" "${src_item}" >> "${additions_log}"
		"${ECHO}" "${shd_item}" >> "${additions_log}"
	fi
done

if [ -s "${additions_log}" ]
then
	"${TAR}" --no-recursion -czf "${additions_tar}" -T "${additions_log}"
fi
"${RM}" -f "${additions_log}"

# Update deletion timestamp marker in shadow tree
"${RM}" -f "${shadow_dir}/webroot_sync_timestamp.del"
"${DATE}" +%s > "${shadow_dir}/webroot_sync_timestamp.del"

# Detect files, symlinks, and directories present in shadow tree that were removed from target_directory
"${RSYNC}" -ri --dry-run --ignore-existing "${exclude_arg}" --exclude="webroot_sync_timestamp.del" "${shadow_dir}/" "${target_directory}/" | \
"${AWK}" '/^(>f|>L|cd)/ { $1=""; sub(/^ /, ""); print }' | \
while IFS= read -r rel_path
do
	rel_path="${rel_path%/}"
	[ -z "${rel_path}" ] && continue
	src_item="${target_directory}/${rel_path}"
	shd_item="${shadow_dir}/${rel_path}"

	if [ ! -e "${src_item}" ] && [ ! -L "${src_item}" ]
	then
		if [ -d "${shd_item}" ] && [ ! -L "${shd_item}" ]
		then
			"${ECHO}" "DIR:${src_item}" >> "${deletions_log}"
			"${RM}" -rf "${shd_item}"
		else
			"${ECHO}" "${src_item}" >> "${deletions_log}"
			"${RM}" -f "${shd_item}"
		fi
	fi
done

# Remove empty directories cleanly (excluding the root directories themselves)
"${FIND}" "${target_directory}" -mindepth 1 -type d -empty -delete 2>/dev/null || true
"${FIND}" "${shadow_dir}" -mindepth 1 -type d -empty -delete 2>/dev/null || true

rnd="$("${SHUF}" -i1-10000 -n1)"
datastore_ops="${HOME}/services/datastore/operations"

if [ -f "${additions_tar}" ]
then
	"${put_to_datastore_script}" "${bucket_type}" "${additions_tar}" "filesystem-sync/${bucket_type}/additions/" "distributed" "no" "${target_directory}"
	hist_tar="${sync_out_dir}/additions/additions.${machine_ip}-${processing_time}-${rnd}.tar.gz"
	"${MV}" "${additions_tar}" "${hist_tar}"
	"${put_to_datastore_script}" "${bucket_type}" "${hist_tar}" "filesystem-sync/${bucket_type}/historical/additions/" "distributed" "no" "${target_directory}"
	"${RM}" -f "${hist_tar}"
fi

if [ -f "${deletions_log}" ] && [ -s "${deletions_log}" ]
then
	"${put_to_datastore_script}" "${bucket_type}" "${deletions_log}" "filesystem-sync/${bucket_type}/deletions/" "distributed" "no" "${target_directory}"
	hist_log="${sync_out_dir}/deletions/deletions.${machine_ip}-${processing_time}-${rnd}.log"
	"${MV}" "${deletions_log}" "${hist_log}"
	"${put_to_datastore_script}" "${bucket_type}" "${hist_log}" "filesystem-sync/${bucket_type}/historical/deletions/" "distributed" "no" "${target_directory}"
	"${RM}" -f "${hist_log}"
fi

exit 0
