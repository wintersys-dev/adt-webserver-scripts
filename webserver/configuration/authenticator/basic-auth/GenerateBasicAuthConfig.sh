#!/bin/sh
#: Name:        GenerateBasicAuthConfig.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (GenerateBasicAuthConfig.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       GenerateBasicAuthConfig.sh [options]
#:              GenerateBasicAuthConfig.sh [-h|--help]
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

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
get_ip_script="${HOME}/utilities/processing/GetIP.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
mount_datastore_script="${HOME}/services/datastore/operations/MountDatastore.sh"
put_to_datastore_script="${HOME}/services/datastore/operations/PutToDatastore.sh"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURLORIGINAL')"
USER_EMAIL_DOMAIN="$("${extract_config_value_script}" 'USEREMAILDOMAIN')"
MULTI_REGION="$("${extract_config_value_script}" 'MULTIREGION')"
machine_ip="$("${get_ip_script}")"

datastore_scope="local"
if [ "${MULTI_REGION}" = "1" ]
then
	datastore_scope="distributed"
fi

if [ ! -d ${HOME}/runtime/authenticator ]
then
	"${MKDIR}" -p ${HOME}/runtime/authenticator
fi

basic_auth_file="${HOME}/runtime/authenticator/basic-auth.dat.${machine_ip}"
basic_auth_previous_credentials="${HOME}/runtime/authenticator/previous-basic-auth-credentials.dat"

"${TOUCH}" ${basic_auth_previous_credentials}

if [ -f /var/www/basic-auth/basic-auth.dat ]
then
	"${MV}" /var/www/basic-auth/basic-auth.dat ${basic_auth_file}.$$
else
	exit
fi
basic_auth_updated="0"
for data in $("${CAT}" ${basic_auth_file}.$$)
do
	username="$(${ECHO} ${data} | ${AWK} -F':' '{print $1}')"
	password="p$(${OPENSSL} rand -base64 32 | ${TR} -cd 'a-z0-9' | "${CUT}" -b 1-8)p"

	if [ "$(${ECHO} ${username} | ${GREP} "${USER_EMAIL_DOMAIN}$")" != "" ]
	then
		if [ ! -f ${basic_auth_file} ]
		then
			"${HTPASSWD}" -b -c ${basic_auth_file} ${username} ${password}
		else
			"${SED}" -i "/^${username}:/d" ${basic_auth_file}
			"${HTPASSWD}" -b ${basic_auth_file} ${username} ${password}
		fi

		"${SED}" -i "s/^${username}:/NEW:${username}:/g" ${basic_auth_file}
		message="<!DOCTYPE html> <html> <body> <h1>The basic auth password you requested for ${WEBSITE_URL} is: ${password} </body> </html>"
		"${send_email_script}" "Basic Auth password request" "${message}" MANDATORY ${username} "HTML" "AUTHENTICATION"
		basic_auth_updated="1"
	fi
done

if [ -f ${basic_auth_file}.$$ ]
then
	"${RM}" ${basic_auth_file}.$$
fi

if [ "${basic_auth_updated}" = "1" ]
then
	"${mount_datastore_script}" "basic-auth-credentials" "${datastore_scope}"
	"${put_to_datastore_script}" "basic-auth-credentials" ${basic_auth_file} "basic-auth-credentials" "${datastore_scope}" "no"
fi
