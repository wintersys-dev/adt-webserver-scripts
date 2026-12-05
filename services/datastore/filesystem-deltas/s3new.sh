#!/bin/sh
#: Name:        s3new.sh
#: Purpose:     Zero-database single-publisher / multi-subscriber filesystem delta synchronizer
#:              over S3 with crash-safe sequence recovery and SHA-256 package verification.
#:              Topology:    Strict single-publisher (push) and multi-subscriber (pull) ordered via
#:              monotonic S3 manifest sequence files (latest.seq + manifest.<seq>.idx).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SyncFilesystemDeltasViaS3.sh <push|pull|housekeep|reset> "<target_dir>" <bucket_type> [post_sync_cmd]
#:              SyncFilesystemDeltasViaS3.sh [-h|--help]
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

fi

if [ -r /home/homedir.dat ]
then
	TOOLKIT_ROOT="$(cat /home/homedir.dat)"
elif [ -r /home/buildhome.dat ]
then
	TOOLKIT_ROOT="$(${CAT} /home/buildhome.dat)"
else
	"${ECHO}" "Error: Neither /home/homedir.dat nor /home/buildhome.dat found" >&2
	exit 1
fi

datastore_cache_script="${datastore_ops_dir}/DatastoreCache.sh"
list_from_datastore_script="${datastore_ops_dir}/ListFromDatastore.sh"
mount_datastore_script="${datastore_ops_dir}/MountDatastore.sh"
delete_from_datastore_script="${datastore_ops_dir}/DeleteFromDatastore.sh"
get_from_datastore_script="${datastore_ops_dir}/GetFromDatastore.sh"
put_to_datastore_script="${datastore_ops_dir}/PutToDatastore.sh"

HOME="${TOOLKIT_ROOT}"
export HOME TOOLKIT_ROOT

operation_mode="${1}"
target_dir="${2%/}"
bucket_type="${3}"
post_sync_cmd="${4}"

if [ -z "${operation_mode}" ] || [ -z "${target_dir}" ] || [ -z "${bucket_type}" ]
then
	"${ECHO}" "Usage: $0 <push|pull|housekeep|reset> \"<target_dir>\" <bucket_type> [post_sync_cmd]" >&2
	exit 1
fi

shadow_dir="${target_dir}1"
datastore_ops_dir="${TOOLKIT_ROOT}/services/datastore/operations"
cache_script="${datastore_cache_script}"

sync_runtime_dir="${TOOLKIT_ROOT}/runtime/filesystem_sync_s3/${bucket_type}"
outgoing_dir="${sync_runtime_dir}/outgoing"
incoming_dir="${sync_runtime_dir}/incoming"
last_seq_file="${sync_runtime_dir}/.last_seq"
inflight_seq_file="${sync_runtime_dir}/.publishing_seq"
bucket_mounted_marker="${sync_runtime_dir}/.bucket_mounted"
s3_prefix="filesystem-sync/${bucket_type}"

"${MKDIR}" -p "${outgoing_dir}" "${incoming_dir}"

compute_sha256() {
	"${SHA256SUM}" "${1}" | "${AWK}" '{print $1}'
}

if [ ! -f "${bucket_mounted_marker}" ]
then
	bucket_specifier="$(${ECHO} "${target_dir}" | ${SED} 's:/:-:g')"
	if ! "${list_from_datastore_script}" "${bucket_type}" "" "${target_dir}" >/dev/null 2>&1
	then
		"${mount_datastore_script}" "${bucket_type}" "distributed" "${bucket_specifier}" || exit 1
	fi
	"${TOUCH}" "${bucket_mounted_marker}"
fi

# RESET MODE
if [ "${operation_mode}" = "reset" ]
then
	bucket_s3_files="$("${list_from_datastore_script}" "${bucket_type}" "${s3_prefix}" "${target_dir}" 2>/dev/null || true)"
	for obj_name in ${bucket_s3_files}
	do
		[ -n "${obj_name}" ] && "${delete_from_datastore_script}" \
		"${bucket_type}" "${s3_prefix}/${obj_name}" "distributed" "${target_dir}" || true
	done

	[ -x "${cache_script}" ] && "${cache_script}" invalidate "${bucket_type}" "${s3_prefix}/latest.seq" "${target_dir}" || true

	"${RM}" -rf "${shadow_dir}" "${last_seq_file}" "${inflight_seq_file}" "${bucket_mounted_marker}" \
	"${outgoing_dir}/"* "${incoming_dir}/"*
	exit 0
fi

# HOUSEKEEP MODE
if [ "${operation_mode}" = "housekeep" ]
then
	keep_window="200"
	[ -x "${cache_script}" ] && "${cache_script}" invalidate "${bucket_type}" "${s3_prefix}/latest.seq" "${target_dir}" || true
	"${RM}" -f "${incoming_dir}/latest.seq"

	"${get_from_datastore_script}" "${bucket_type}" "${s3_prefix}/latest.seq" "${incoming_dir}" "${target_dir}" 2>/dev/null || exit 0
	[ ! -f "${incoming_dir}/latest.seq" ] && exit 0

	head_seq="$(${CAT} "${incoming_dir}/latest.seq" 2>/dev/null || ${ECHO} "0")"
	"${RM}" -f "${incoming_dir}/latest.seq"
	case "${head_seq}" in ''|*[!0-9]*) exit 0 ;; esac

	cutoff_seq="$(( head_seq - keep_window ))"
	if [ "${cutoff_seq}" -gt 0 ]
	then
		bucket_s3_files="$("${list_from_datastore_script}" "${bucket_type}" "${s3_prefix}" "${target_dir}" 2>/dev/null || true)"
		for obj_name in ${bucket_s3_files}
		do
			obj_seq=""
			case "${obj_name}" in
				manifest.*.idx) obj_seq="${obj_name#manifest.}"; obj_seq="${obj_seq%.idx}" ;;
				add.*.tar.gz)   obj_seq="${obj_name#add.}";      obj_seq="${obj_seq%.tar.gz}" ;;
				del.*.log)      obj_seq="${obj_name#del.}";      obj_seq="${obj_seq%.log}" ;;
			esac

			case "${obj_seq}" in
				''|*[!0-9]*) ;;
				*)
					if [ "${obj_seq}" -le "${cutoff_seq}" ]
					then
						"${delete_from_datastore_script}" \
						"${bucket_type}" "${s3_prefix}/${obj_name}" "distributed" "${target_dir}" || true
					fi ;;
			esac
		done
	fi

	"${FIND}" "${outgoing_dir}" "${incoming_dir}" -type f -mmin +60 -delete 2>/dev/null || true
	exit 0
fi
# PUSH MODE (Crash-safe sequence recovery + SHA-256 package signing)
if [ "${operation_mode}" = "push" ]
then
	if [ ! -d "${target_dir}" ]
	then
		"${ECHO}" "Error: Target directory ${target_dir} does not exist" >&2
		exit 1
	fi

	if [ ! -d "${shadow_dir}" ]
	then
		"${MKDIR}" -p "${shadow_dir}"
		"${RSYNC}" -a "${target_dir}/" "${shadow_dir}/"
		exit 0
	fi

	# 1. Read local sequence state and check for interrupted prior push
	local_seq="0"
	[ -f "${last_seq_file}" ] && local_seq="$(${CAT} "${last_seq_file}" 2>/dev/null || ${ECHO} "0")"
	case "${local_seq}" in ''|*[!0-9]*) local_seq="0" ;; esac

	inflight_seq="0"
	if [ -f "${inflight_seq_file}" ]
	then
		inflight_seq="$(${CAT} "${inflight_seq_file}" 2>/dev/null || ${ECHO} "0")"
		case "${inflight_seq}" in ''|*[!0-9]*) inflight_seq="0" ;; esac
	fi

	# 2. Retrieve authoritative remote latest.seq
	[ -x "${cache_script}" ] && "${cache_script}" invalidate "${bucket_type}" "${s3_prefix}/latest.seq" "${target_dir}" || true
	"${RM}" -f "${outgoing_dir}/latest.seq"
	"${get_from_datastore_script}" "${bucket_type}" "${s3_prefix}/latest.seq" "${outgoing_dir}" "${target_dir}" 2>/dev/null || true

	remote_seq="0"
	if [ -f "${outgoing_dir}/latest.seq" ]
	then
		remote_seq="$(${CAT} "${outgoing_dir}/latest.seq" 2>/dev/null || ${ECHO} "0")"
		"${RM}" -f "${outgoing_dir}/latest.seq"
		case "${remote_seq}" in ''|*[!0-9]*) remote_seq="0" ;; esac
	fi

	# 3. Determine highest committed sequence without reusing any published or orphaned sequence
	base_seq="${local_seq}"
	[ "${remote_seq}" -gt "${base_seq}" ] && base_seq="${remote_seq}"
	[ "${inflight_seq}" -gt "${base_seq}" ] && base_seq="${inflight_seq}"
	next_seq="$(( base_seq + 1 ))"

	# 4. Probe S3 for any orphaned objects at next_seq (e.g., if .publishing_seq was lost) and advance past them
	while :
	do
		orphan_check="$("${list_from_datastore_script}" "${bucket_type}" "${s3_prefix}/manifest.${next_seq}.idx" "${target_dir}" 2>/dev/null || true)"
		if [ -n "${orphan_check}" ]
		then
			next_seq="$(( next_seq + 1 ))"
		else
			break
		fi
	done

	# Reconcile local .last_seq if remote was ahead (e.g., after local state recovery)
	if [ "${remote_seq}" -gt "${local_seq}" ]
	then
		"${ECHO}" "${remote_seq}" > "${last_seq_file}"
	fi

	add_rel="${outgoing_dir}/add.${next_seq}.rel"
	add_list="${outgoing_dir}/add.${next_seq}.list"
	add_tar="${outgoing_dir}/add.${next_seq}.tar.gz"
	del_rel="${outgoing_dir}/del.${next_seq}.rel"
	del_log="${outgoing_dir}/del.${next_seq}.log"
	manifest_file="${outgoing_dir}/manifest.${next_seq}.idx"
	seq_marker="${outgoing_dir}/latest.seq"
	: > "${add_rel}"; : > "${add_list}"; : > "${del_rel}"; : > "${del_log}"; : > "${manifest_file}"

	"${RSYNC}" -rli --checksum --dry-run "${target_dir}/" "${shadow_dir}/" | \
	"${AWK}" '/^(>f|>L|cL|cd)/ { $1=""; sub(/^ /, ""); print }' | \
	while IFS= read -r rel_path
	do
		rel_path="${rel_path%/}"
		[ -z "${rel_path}" ] && continue
		full_path="${target_dir}/${rel_path}"
		if [ -L "${full_path}" ] || [ -f "${full_path}" ] || [ -d "${full_path}" ]
		then
			"${ECHO}" "${rel_path}" >> "${add_rel}"
			"${ECHO}" "${full_path}" >> "${add_list}"
		fi
	done

	"${RSYNC}" -rli --dry-run --delete "${target_dir}/" "${shadow_dir}/" | \
	"${AWK}" '/^\*deleting / { sub(/^\*deleting   */, ""); sub(/\/$/, ""); if ($0 != "") print }' | \
	"${SORT}" | \
	"${AWK}" 'NR == 1 { prev = $0; print; next } index($0, prev "/") != 1 { prev = $0; print }' | \
	while IFS= read -r rel_path
	do
		full_path="${target_dir}/${rel_path}"
		shadow_path="${shadow_dir}/${rel_path}"
		"${ECHO}" "${rel_path}" >> "${del_rel}"
		if [ -d "${shadow_path}" ] && [ ! -L "${shadow_path}" ]
		then
			"${ECHO}" "DIR:${full_path}" >> "${del_log}"
		else
			"${ECHO}" "${full_path}" >> "${del_log}"
		fi
	done

	if [ ! -s "${del_log}" ] && [ ! -s "${add_list}" ]
	then
		"${RM}" -f "${add_rel}" "${add_list}" "${del_rel}" "${del_log}" "${manifest_file}" "${inflight_seq_file}"
		exit 0
	fi

	# Record in-flight sequence marker before uploading any objects to S3
	"${ECHO}" "${next_seq}" > "${inflight_seq_file}"

	"${ECHO}" "VERSION:1" > "${manifest_file}"
	"${ECHO}" "SEQUENCE:${next_seq}" >> "${manifest_file}"

	if [ -s "${del_log}" ]
	then
		del_sha="$(compute_sha256 "${del_log}")"
		[ -z "${del_sha}" ] && exit 1
		"${put_to_datastore_script}" "${bucket_type}" "${del_log}" "${s3_prefix}/" "distributed" "no" "${target_dir}" || exit 1
		"${ECHO}" "DEL:del.${next_seq}.log" >> "${manifest_file}"
		"${ECHO}" "DEL_SHA256:${del_sha}" >> "${manifest_file}"
	fi

	if [ -s "${add_list}" ]
	then
		"${TAR}" --no-recursion --ignore-failed-read -czf "${add_tar}" -T "${add_list}"
		add_sha="$(compute_sha256 "${add_tar}")"
		[ -z "${add_sha}" ] && exit 1
		"${put_to_datastore_script}" "${bucket_type}" "${add_tar}" "${s3_prefix}/" "distributed" "no" "${target_dir}" || exit 1
		"${ECHO}" "ADD:add.${next_seq}.tar.gz" >> "${manifest_file}"
		"${ECHO}" "ADD_SHA256:${add_sha}" >> "${manifest_file}"
	fi

	# Publish manifest first, then advertise transaction via latest.seq strictly last
	"${put_to_datastore_script}" "${bucket_type}" "${manifest_file}" "${s3_prefix}/" "distributed" "no" "${target_dir}" || exit 1
	"${ECHO}" "${next_seq}" > "${seq_marker}"
	"${put_to_datastore_script}" "${bucket_type}" "${seq_marker}" "${s3_prefix}/" "distributed" "no" "${target_dir}" || exit 1

	# Update local shadow directory and commit local sequence state
	if [ -s "${del_rel}" ]
	then
		while IFS= read -r rel_path
		do
			[ -z "${rel_path}" ] && continue
			shadow_path="${shadow_dir}/${rel_path}"
			if [ -d "${shadow_path}" ] && [ ! -L "${shadow_path}" ]; then "${RM}" -rf "${shadow_path}"; else "${RM}" -f "${shadow_path}"; fi
		done < "${del_rel}"
	fi
	[ -s "${add_rel}" ] && "${RSYNC}" -a --ignore-missing-args --files-from="${add_rel}" "${target_dir}/" "${shadow_dir}/"

	"${ECHO}" "${next_seq}" > "${last_seq_file}"
	"${RM}" -f "${inflight_seq_file}" "${add_rel}" "${add_list}" "${add_tar}" "${del_rel}" "${del_log}" "${manifest_file}" "${seq_marker}"
	exit 0
fi

# PULL MODE (Manifest validation + mandatory SHA-256 package verification)
if [ "${operation_mode}" = "pull" ]
then
	"${MKDIR}" -p "${target_dir}"
	[ -x "${cache_script}" ] && "${cache_script}" invalidate "${bucket_type}" "${s3_prefix}/latest.seq" "${target_dir}" || true
	"${RM}" -f "${incoming_dir}/latest.seq"

	"${get_from_datastore_script}" "${bucket_type}" "${s3_prefix}/latest.seq" "${incoming_dir}" "${target_dir}" 2>/dev/null || exit 0
	[ ! -f "${incoming_dir}/latest.seq" ] && exit 0

	head_seq="$(${CAT} "${incoming_dir}/latest.seq" 2>/dev/null || ${ECHO} "0")"
	"${RM}" -f "${incoming_dir}/latest.seq"
	case "${head_seq}" in ''|*[!0-9]*) exit 0 ;; esac

	applied_seq="0"
	[ -f "${last_seq_file}" ] && applied_seq="$(${CAT} "${last_seq_file}" 2>/dev/null || ${ECHO} "0")"
	case "${applied_seq}" in ''|*[!0-9]*) applied_seq="0" ;; esac

	[ "${head_seq}" -lt "${applied_seq}" ] && applied_seq="0"
	[ "${head_seq}" -eq "${applied_seq}" ] && exit 0

	changes_applied="0"
	next_to_apply="$(( applied_seq + 1 ))"
	while [ "${next_to_apply}" -le "${head_seq}" ]
	do
		manifest_name="manifest.${next_to_apply}.idx"
		manifest_path="${incoming_dir}/${manifest_name}"
		"${RM}" -f "${manifest_path}"
		"${get_from_datastore_script}" "${bucket_type}" "${s3_prefix}/${manifest_name}" "${incoming_dir}" "${target_dir}"
		[ ! -f "${manifest_path}" ] && exit 1

		manifest_ver=""
		manifest_seq=""
		del_pkg=""
		del_expected_sha=""
		add_pkg=""
		add_expected_sha=""

		while IFS=: read -r m_key m_val
		do
			[ -z "${m_key}" ] && continue
			case "${m_key}" in
				VERSION)    manifest_ver="${m_val}" ;;
				SEQUENCE)   manifest_seq="${m_val}" ;;
				DEL)        del_pkg="${m_val}" ;;
				DEL_SHA256) del_expected_sha="${m_val}" ;;
				ADD)        add_pkg="${m_val}" ;;
				ADD_SHA256) add_expected_sha="${m_val}" ;;
			esac
		done < "${manifest_path}"

		# Validate sequence header if VERSION:1 manifest is present
		if [ -n "${manifest_ver}" ]
		then
			if [ "${manifest_ver}" != "1" ] || [ "${manifest_seq}" != "${next_to_apply}" ]
			then
				"${ECHO}" "Error: Manifest ${manifest_name} header mismatch (ver=${manifest_ver}, seq=${manifest_seq})" >&2
				"${RM}" -f "${manifest_path}"
				exit 1
			fi
		fi

		# Process DEL package (download -> verify SHA-256 -> apply)
		if [ -n "${del_pkg}" ]
		then
			del_local="${incoming_dir}/${del_pkg}"
			"${RM}" -f "${del_local}"
			"${get_from_datastore_script}" "${bucket_type}" "${s3_prefix}/${del_pkg}" "${incoming_dir}" "${target_dir}"
			[ ! -f "${del_local}" ] && exit 1

			if [ -n "${del_expected_sha}" ]
			then
				del_actual_sha="$(compute_sha256 "${del_local}")"
				if [ "${del_actual_sha}" != "${del_expected_sha}" ]
				then
					"${ECHO}" "Error: SHA-256 mismatch for ${del_pkg} (expected ${del_expected_sha}, got ${del_actual_sha})" >&2
					"${RM}" -f "${del_local}" "${manifest_path}"
					exit 1
				fi
			elif [ "${manifest_ver}" = "1" ]
			then
				"${ECHO}" "Error: Missing DEL_SHA256 in ${manifest_name}" >&2
				"${RM}" -f "${del_local}" "${manifest_path}"
				exit 1
			fi

			while IFS= read -r del_target
			do
				case "${del_target}" in
					DIR:"${target_dir}"/*)
						d_path="${del_target#DIR:}"
						[ -d "${d_path}" ] && [ ! -L "${d_path}" ] && "${RM}" -rf "${d_path}"
						;;
					"${target_dir}"/*)
						[ -L "${del_target}" ] || [ -f "${del_target}" ] && "${RM}" -f "${del_target}"
						;;
				esac
			done < "${del_local}"
			"${RM}" -f "${del_local}"
		fi

		# Process ADD package (download -> verify SHA-256 -> extract)
		if [ -n "${add_pkg}" ]
		then
			add_local="${incoming_dir}/${add_pkg}"
			"${RM}" -f "${add_local}"
			"${get_from_datastore_script}" "${bucket_type}" "${s3_prefix}/${add_pkg}" "${incoming_dir}" "${target_dir}"
			[ ! -f "${add_local}" ] && exit 1

			if [ -n "${add_expected_sha}" ]
			then
				add_actual_sha="$(compute_sha256 "${add_local}")"
				if [ "${add_actual_sha}" != "${add_expected_sha}" ]
				then
					"${ECHO}" "Error: SHA-256 mismatch for ${add_pkg} (expected ${add_expected_sha}, got ${add_actual_sha})" >&2
					"${RM}" -f "${add_local}" "${manifest_path}"
					exit 1
				fi
			elif [ "${manifest_ver}" = "1" ]
			then
				"${ECHO}" "Error: Missing ADD_SHA256 in ${manifest_name}" >&2
				"${RM}" -f "${add_local}" "${manifest_path}"
				exit 1
			fi

			if ! "${TAR}" -xzf "${add_local}" -C /
			then
				"${RM}" -f "${add_local}" "${manifest_path}"
				exit 1
			fi
			"${RM}" -f "${add_local}"
		fi

		"${RM}" -f "${manifest_path}"
		"${ECHO}" "${next_to_apply}" > "${last_seq_file}"
		changes_applied="1"
		next_to_apply="$(( next_to_apply + 1 ))"
	done

	if [ "${changes_applied}" = "1" ] && [ -n "${post_sync_cmd}" ]
	then
		/bin/sh -c "${post_sync_cmd}" || true
	fi
	exit 0
fi

"${ECHO}" "Error: Unknown mode '${operation_mode}'" >&2
exit 1
