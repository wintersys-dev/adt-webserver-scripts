#!/bin/sh
#: Name:        VerifyBackupPresent.sh
#: Purpose:     Downloads the webroot backup archive from the datastore, extracts it, and verifies the integrity marker.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       VerifyBackupPresent.sh "<periodicity>"
#:              VerifyBackupPresent.sh [-h|--help]
#:              Parameters:
#:              $1         [Required] Backup periodicity (hourly, daily, weekly, monthly, bimonthly, shutdown, manual)
#:              Environment:
#:              HOME       Resolved automatically from /home/homedir.dat
#:              Dependencies:
#:              - /home/homedir.dat
#:              - ${HOME}/utilities/config/ExtractConfigValue.sh
#:              - ${HOME}/services/datastore/operations/GetFromDatastore.sh
#:              - ${HOME}/services/email/SendEmail.sh
#:              - External binaries: cat, echo, grep, cut, awk, mkdir, rm, tar
#:              Exit Codes:
#:              0          Webroot backup archive retrieved and verified as consistent
#:              1          Missing arguments, missing config, extraction failure, or missing integrity marker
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

# Resolve the toolkit root directory from the server tracking file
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
	echo "Application root configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
get_from_datastore_script="${HOME}/services/datastore/operations/GetFromDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

# Validate required periodicity argument
if [ -z "${1}" ]
then
	"${ECHO}" "Error: Backup periodicity parameter is required." >&2
	"${ECHO}" "Usage: $0 <hourly|daily|weekly|monthly|bimonthly|shutdown|manual>" >&2
	exit 1
fi

period="${1}"

# Extract website, build, and multi-region configuration values
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
WEBSITE_SUBDOMAIN="$(${ECHO} "${WEBSITE_URL}" | ${AWK} -F'.' '{print $1}')"
WEBSITE_NAME="$(${ECHO} "${WEBSITE_URL}" | ${AWK} -F'.' '{print $2}')"
BUILD_ARCHIVE_CHOICE="$("${extract_config_value_script}" 'BUILDARCHIVECHOICE')"
BUILD_IDENTIFIER="$("${extract_config_value_script}" 'BUILDIDENTIFIER')"
CLOUDHOST="$("${extract_config_value_script}" 'CLOUDHOST')"
MULTI_REGION="$("${extract_config_value_script}" 'MULTIREGION')"
PRIMARY_REGION="$("${extract_config_value_script}" 'PRIMARYREGION')"

provider_id=""
if [ "${MULTI_REGION}" = "1" ] && [ "${PRIMARY_REGION}" = "0" ]
then
	provider_id="-${CLOUDHOST}"
fi

bucket_suffix="${period}${provider_id}"
APPLICATION_REPOSITORY_NAME="${WEBSITE_SUBDOMAIN}-${WEBSITE_NAME}-webroot-sourcecode-${period}-${BUILD_IDENTIFIER}"

# Prepare clean verification workspace and guarantee cleanup on exit
verify_dir="${HOME}/backupverification"
trap 'cd "${HOME}" && /bin/rm -rf "${verify_dir}"' EXIT

if [ -d "${verify_dir}" ]
then
	"${RM}" -rf "${verify_dir}"
fi
"${MKDIR}" -p "${verify_dir}"

cd "${verify_dir}"

# Retrieve and extract backup archive from datastore
backup_file="applicationsourcecode.tar.gz"
archive_path="${verify_dir}/${backup_file}"

set +e
"${get_from_datastore_script}" "backup-webroot" "${backup_file}" "." "${bucket_suffix}"
get_status="$?"
set -e

if [ "${get_status}" -eq 0 ] && [ -f "${archive_path}" ]
then
	set +e
	"${TAR}" -xzf "${archive_path}" -C "${verify_dir}"
	tar_status="$?"
	set -e
else
	tar_status="1"
fi

# Verify integrity marker presence and dispatch notification
if [ "${tar_status}" -ne 0 ] || [ ! -f "${verify_dir}/XXXXXX-DO_NOT_REMOVE" ]
then
	"${ECHO}" "Backup not verified as consistent" >&2
	"${send_email_script}" "Potential missing webroot backup for periodicity ${period} (${BUILD_ARCHIVE_CHOICE}) in your datastore" "A backup that I expected (${APPLICATION_REPOSITORY_NAME}) seems to be missing or corrupt in the datastore." "ERROR"
	exit 1
else
	"${ECHO}" "Backup verified as consistent"
	"${send_email_script}" "Backup has been made to your datastore" "A backup (${APPLICATION_REPOSITORY_NAME}) has been successfully written and verified in your datastore." "INFO"
fi

exit 0
