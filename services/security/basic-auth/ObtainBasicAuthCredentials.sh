#!/bin/sh
#: Name:        ObtainBasicAuthCredentials.sh
#: Purpose:     Syncs HTTP Basic Auth credential entries from S3 and updates the active webserver .htpasswd file.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ObtainBasicAuthCredentials.sh
#:              ObtainBasicAuthCredentials.sh [-h|--help]
#:              Parameters:
#:              None       Reads WEBSERVERCHOICE from configuration and syncs the "basic-auth-credentials" datastore bucket.
#:              Environment:
#:              HOME       Resolved automatically from /home/homedir.dat and exported
#:              Dependencies:
#:              - /home/homedir.dat
#:              - ${HOME}/utilities/config/CheckConfigValue.sh
#:              - ${HOME}/services/datastore/operations/SyncFromDatastore.sh
#:              - External binaries: cat, echo, printf, grep, cut, sed, mkdir, rm, touch, chmod, chown
#:              Exit Codes:
#:              0          Basic authentication credentials synced and applied cleanly
#:              1          Missing /home/homedir.dat, unsupported webserver choice, or sync/file failure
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

# Resolve the server toolkit root directory from /home/homedir.dat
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
	"${ECHO}" "Application framework configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
sync_from_datastore_script="${HOME}/services/datastore/operations/SyncFromDatastore.sh"

if [ -z "${HOME}" ] || [ ! -d "${HOME}" ]
then
	"${ECHO}" "Error: Resolved HOME directory '${HOME}' is invalid." >&2
	exit 1
fi

config_checker="${check_config_value_script}"
if [ ! -x "${config_checker}" ]
then
	"${ECHO}" "Error: CheckConfigValue.sh missing or not executable at ${config_checker}" >&2
	exit 1
fi

basic_auth_file=""
if [ "$("${config_checker}" 'WEBSERVERCHOICE:APACHE')" = "1" ]
then
	basic_auth_file="/etc/apache2/.htpasswd"
elif [ "$("${config_checker}" 'WEBSERVERCHOICE:NGINX')" = "1" ]
then
	basic_auth_file="/etc/nginx/.htpasswd"
elif [ "$("${config_checker}" 'WEBSERVERCHOICE:LIGHTTPD')" = "1" ]
then
	basic_auth_file="/etc/lighttpd/.htpasswd"
fi

if [ -z "${basic_auth_file}" ]
then
	"${ECHO}" "Error: Unable to determine target .htpasswd path from WEBSERVERCHOICE." >&2
	exit 1
fi

auth_dir="${HOME}/runtime/authenticator"
if [ ! -d "${auth_dir}" ]
then
	"${MKDIR}" -p "${auth_dir}"
fi

aggregate_file="${auth_dir}/aggregate-basic-auth-$$.dat"
cleanup_temp()
{
	"${RM}" -f "${aggregate_file}"
}
trap cleanup_temp EXIT INT TERM

"${sync_from_datastore_script}" "basic-auth-credentials" "${auth_dir}"

(
umask 077
: > "${aggregate_file}"
for cred_file in "${auth_dir}/basic-auth-credentials"/basic-auth*
do
	if [ -f "${cred_file}" ]
	then
		"${CAT}" "${cred_file}" >> "${aggregate_file}"
		"${RM}" -f "${cred_file}"
	fi
done
)

if [ ! -f "${basic_auth_file}" ]
then
	(
	umask 077
	"${TOUCH}" "${basic_auth_file}"
	)
fi

while IFS= read -r raw_line
do
	[ -z "${raw_line}" ] && continue

	clean_cred="${raw_line#NEW:}"
	username="${clean_cred%%:*}"

	if [ -z "${username}" ] || [ "${username}" = "${clean_cred}" ]
	then
		"${ECHO}" "Warning: Skipping malformed basic-auth entry." >&2
		continue
	fi

	# Escape regex metacharacters in username and match exact "username:" prefix
	escaped_user="$("${PRINTF}" '%s' "${username}" | "${SED}" -e 's/[\\.*^$[\]|]/\\&/g')"
	"${SED}" -i "/^${escaped_user}:/d" "${basic_auth_file}"
	printf '%s\n' "${clean_cred}" >> "${basic_auth_file}"
done < "${aggregate_file}"

"${CHMOD}" 600 "${basic_auth_file}"
"${CHOWN}" www-data:www-data "${basic_auth_file}"

exit 0
