#!/bin/sh
#: Name:        delta_index_s3.sh
#: Purpose:     S3 manifest-backed delta index driver for SyncFilesystemDeltas.sh.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       Sourced by SyncFilesystemDeltas.sh when using the 's3' index backend.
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


datastore_cache_script="${datastore_ops_dir}/DatastoreCache.sh"
cache_script="${datastore_cache_script}"
s3_prefix="filesystem-sync/${bucket_type}"
manifest_s3_key="${s3_prefix}/index.manifest"
local_manifest="${incoming_staging_dir}/index.manifest"
pub_manifest="${outgoing_staging_dir}/index.manifest"

fetch_manifest() {
	dest_file="${1}"
	"${RM}" -f "${dest_file}"
	[ -x "${cache_script}" ] && "${cache_script}" invalidate "${bucket_type}" "${manifest_s3_key}" "${webroot_dir}" >/dev/null 2>&1 || true
	"${get_from_datastore_script}" "${bucket_type}" "${manifest_s3_key}" "$(${DIRNAME} "${dest_file}")" "${webroot_dir}" >/dev/null 2>&1 || true
	[ -f "${dest_file}" ] || : > "${dest_file}"
}

index_get_max_id() {
	fetch_manifest "${local_manifest}"
	if [ -s "${local_manifest}" ]
	then
		"${AWK}" -F'\t' 'NF>=1 && $1 ~ /^[0-9]+$/ { m=$1 } END { print m+0 }' "${local_manifest}"
	else
		"${ECHO}" "0"
	fi
}

index_fetch_pending() {
	since_id="${1}"; out_file="${2}"
	: > "${out_file}"
	[ ! -s "${local_manifest}" ] && return 0
	tab_d="$(${PRINTF} '\t')"
	while IFS="${tab_d}" read -r d_id d_node d_op d_key d_sha d_ep
	do
		[ -z "${d_id}" ] && continue
		case "${d_id}" in ''|*[!0-9]*) continue ;; esac
		[ "${d_id}" -le "${since_id}" ] && continue
		"${PRINTF}" '%s\t%s\t%s\t%s\t%s\n' "${d_id}" "${d_node}" "${d_op}" "${d_key}" "${d_sha}" >> "${out_file}"
	done < "${local_manifest}"
}

index_publish_delta() {
	op_type="${1}"; s3_key="${2}"; pkg_sha="${3}"; epoch_ts="${4}"
	if acquire_dist_lock "fs-s3-pub-${bucket_type}" 60
	then
		fetch_manifest "${pub_manifest}"
		cur_max="$(${AWK} -F'\t' 'NF>=1 && $1 ~ /^[0-9]+$/ { m=$1 } END { print m+0 }' "${pub_manifest}")"
		next_id="$(( cur_max + 1 ))"
		"${PRINTF}" '%s\t%s\t%s\t%s\t%s\t%s\n' "${next_id}" "${local_hostname}" "${op_type}" "${s3_key}" "${pkg_sha}" "${epoch_ts}" >> "${pub_manifest}"

		if "${put_to_datastore_script}" "${bucket_type}" "${pub_manifest}" "${s3_prefix}/" "distributed" "no" "${webroot_dir}"
		then
			"${RM}" -f "${pub_manifest}"
			release_dist_lock "fs-s3-pub-${bucket_type}"
			return 0
		fi
		"${RM}" -f "${pub_manifest}"
		release_dist_lock "fs-s3-pub-${bucket_type}"
	fi
	return 1
}

index_housekeep() {
	cutoff_ep="${1}"
	mount_bucket || return 1
	hk_manifest="${incoming_staging_dir}/index.manifest"
	hk_trimmed="${incoming_staging_dir}/index.manifest.trimmed"
	fetch_manifest "${hk_manifest}"

	if [ -s "${hk_manifest}" ]
	then
		: > "${hk_trimmed}"
		tab_d="$(${PRINTF} '\t')"
		while IFS="${tab_d}" read -r m_id m_node m_op m_key m_sha m_epoch
		do
			[ -z "${m_id}" ] && continue
			if [ "${m_epoch:-0}" -lt "${cutoff_ep}" ]
			then
				[ -n "${m_key}" ] && "${delete_from_datastore_script}" "${bucket_type}" "${m_key}" "distributed" "${webroot_dir}" || true
			else
				"${PRINTF}" '%s\t%s\t%s\t%s\t%s\t%s\n' "${m_id}" "${m_node}" "${m_op}" "${m_key}" "${m_sha}" "${m_epoch}" >> "${hk_trimmed}"
			fi
		done < "${hk_manifest}"
		"${MV}" "${hk_trimmed}" "${hk_manifest}"
		"${put_to_datastore_script}" "${bucket_type}" "${hk_manifest}" "${s3_prefix}/" "distributed" "no" "${webroot_dir}" || true
		"${RM}" -f "${hk_manifest}"
	fi
}

index_reset() {
	[ -x "${cache_script}" ] && "${cache_script}" invalidate "${bucket_type}" "${manifest_s3_key}" "${webroot_dir}" >/dev/null 2>&1 || true
}
