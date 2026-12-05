#!/bin/sh
#: Name:        AcceptEmailAddresses.sh
#: Purpose:     This will accept candidate email addresses from the HTML form running on an authenticator
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       AcceptEmailAddresses.sh [options]
#:              AcceptEmailAddresses.sh [-h|--help]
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
mount_datastore_script="${HOME}/services/datastore/operations/MountDatastore.sh"
put_to_datastore_script="${HOME}/services/datastore/operations/PutToDatastore.sh"

MULTI_REGION="$("${extract_config_value_script}" 'MULTIREGION')"
USER_EMAIL_DOMAIN="$("${extract_config_value_script}" 'USEREMAILDOMAIN')"
machine_ip="$("${get_ip_script}")"

datastore_scope="local"
if [ "${MULTI_REGION}" = "1" ]
then
	datastore_scope="distributed"
fi

if [ -f /var/www/wire-guard/authentication-emails.dat ]
then
	"${SED}" -i "/${USER_EMAIL_DOMAIN}/!d" /var/www/wire-guard/authentication-emails.dat
	if [ ! -d ${HOME}/runtime/wire-guard/emails ]
	then
		"${MKDIR}" -p ${HOME}/runtime/wire-guard/emails
	fi

	"${CAT}" /var/www/wire-guard/authentication-emails.dat > ${HOME}/runtime/wire-guard/emails/authentication-emails.dat.${machine_ip}
	"${mount_datastore_script}" "wire-guard-emails" "${datastore_scope}"
	"${put_to_datastore_script}" "wire-guard-emails" ${HOME}/runtime/wire-guard/emails/authentication-emails.dat.${machine_ip} "" "${datastore_scope}" "no"

fi
