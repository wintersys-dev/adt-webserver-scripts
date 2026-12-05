#!/bin/sh
#: Name:        DeleteHistoricalAdditions.sh
#: Purpose:     Purges historical delta archives after a full authoritative webroot backup completes.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       DeleteHistoricalAdditions.sh [options]
#:              DeleteHistoricalAdditions.sh [-h|--help]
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
delete_from_datastore_script="${datastore_ops}/DeleteFromDatastore.sh"

target_directory="${1}"
bucket_type="${2:-sync-webroot}"
datastore_ops="${HOME}/services/datastore/operations"

historical_additions="$("${list_from_datastore_script}" "${bucket_type}" "filesystem-sync/${bucket_type}/historical/additions/" "${target_directory}" | ${AWK} -F'/' '{print $NF}' | "${TR}" -d ' \r' || true)"

for addition in ${historical_additions}
do
	"${delete_from_datastore_script}" "${bucket_type}" "filesystem-sync/${bucket_type}/historical/additions/${addition}" "distributed" "${target_directory}"
done

historical_deletions="$("${list_from_datastore_script}" "${bucket_type}" "filesystem-sync/${bucket_type}/historical/deletions/" "${target_directory}" | ${AWK} -F'/' '{print $NF}' | "${TR}" -d ' \r' || true)"

for deletion in ${historical_deletions}
do
	"${delete_from_datastore_script}" "${bucket_type}" "filesystem-sync/${bucket_type}/historical/deletions/${deletion}" "distributed" "${target_directory}"
done

exit 0
