#!/bin/sh
#: Name:        SyncFilesystemsDeltas.sh
#: Purpose:     Backend-agnostic dispatcher for filesystem delta synchronization.
#:              Routes execution to SyncFilesystemDeltasViaDB.sh or SyncFilesystemDeltasViaS3.sh
#:              based on the explicit per-call backend parameter.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SyncFilesystemDeltas.sh <db|s3> <sync|housekeep|reset> "<webroot_dir>" [bucket_type] [retention_days]
#:              SyncFilesystemDeltas.sh [-h|--help]
#:              Examples:
#:              SyncFilesystemDeltas.sh db sync "/var/www/html" "webroot-sync"
#:              SyncFilesystemDeltas.sh s3 sync "/etc/wireguard" "wireguard-auth"
#:              SyncFilesystemDeltas.sh s3 housekeep "/var/www/html" "fleet-updates" 14
#:              SyncFilesystemDeltas.sh db reset "/var/www/html" "webroot-sync"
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

else
	"${ECHO}" "Error: Neither /home/homedir.dat nor /home/buildhome.dat found" >&2
	exit 1
fi

deltas_dir="${HOME}/services/datastore/filesystem-deltas"

sync_filesystem_deltas_via_db_script="${deltas_dir}/SyncFilesystemDeltasViaDB.sh"
sync_filesystem_deltas_via_s3_script="${deltas_dir}/SyncFilesystemDeltasViaS3.sh"

backend="${1}"
if [ -z "${backend}" ]
then
	"${ECHO}" "Usage: $0 <db|s3> <sync|housekeep|reset> \"<webroot_dir>\" [bucket_type] [retention_days]" >&2
	exit 1
fi
shift 1


case "${backend}" in
	db|DB)
		exec "${sync_filesystem_deltas_via_db_script}" "$@"
		;;
	s3|S3)
		exec "${sync_filesystem_deltas_via_s3_script}" "$@"
		;;
	*)
		"${ECHO}" "Error: Invalid backend '${backend}' (expected: db or s3)" >&2
		"${ECHO}" 'Usage: '$0' <db|s3> <sync|housekeep|reset> "<webroot_dir>" [bucket_type] [retention_days]' >&2
		exit 1
		;;
esac
