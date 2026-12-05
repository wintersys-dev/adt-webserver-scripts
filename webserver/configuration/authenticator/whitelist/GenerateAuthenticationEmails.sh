#!/bin/sh
#: Name:        GenerateAuthenticationEmails.sh
#: Purpose:     This will generate a limited access link that a user can access to input their ip address.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       GenerateAuthenticationEmails.sh [options]
#:              GenerateAuthenticationEmails.sh [-h|--help]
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
delete_from_datastore_script="${HOME}/services/datastore/operations/DeleteFromDatastore.sh"
sync_from_datastore_script="${HOME}/services/datastore/operations/SyncFromDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
sync_to_datastore_script="${HOME}/services/datastore/operations/SyncToDatastore.sh"

MULTI_REGION="$("${extract_config_value_script}" 'MULTIREGION')"

datastore_scope="local"
if [ "${MULTI_REGION}" = "1" ]
then
	datastore_scope="distributed"
fi

dates="$(${FIND} /var/www/html | ${GREP} "ip-address" | ${AWK} -F'-' '{print $4}' | "${SED}" 's/\..*$//g' | "${SED}" '/^$/d')"
links=""
current_date="$(${DATE} +%s)"
for date in ${dates}
do
	if [ "$(${EXPR} ${current_date} - ${date})" -gt "1800" ]
	then
		links="$(${FIND} /var/www/html -name "*${date}*" -type f)"
	fi
	all_links="${all_links} ${links}"
done

if [ "${all_links}" != "" ]
then
	for link in ${all_links}
	do
		file="$(${ECHO} ${link} | ${AWK} -F'/' '{print $NF}')"
		"${delete_from_datastore_script}" "whitelist-emailed-links"  "${file}" "${datastore_scope}"
		"${RM}" ${link}
	done
fi

authenticator_no="$(${HOSTNAME} | ${AWK} -F'-' '{print $2}')"
sleep="$(${EXPR} ${authenticator_no} \* 10)"
"${SLEEP}" ${sleep}

"${sync_from_datastore_script}" "whitelist-emailed-links" "/var/www/html"

if [ ! -d ${HOME}/runtime/authenticator ]
then
	"${MKDIR}" ${HOME}/runtime/authenticator
fi

if [ -f /var/www/whitelist/authentication-emails.dat ]
then
	"${MV}" /var/www/whitelist/authentication-emails.dat ${HOME}/runtime/authenticator/authentication-emails.dat
fi

email_list="$(${CAT} ${HOME}/runtime/authenticator/authentication-emails.dat | ${AWK} -F':' '{print $NF}')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
WEBSITE_URL_ORIGINAL="$("${extract_config_value_script}" 'WEBSITEURLORIGINAL')"

for email_address in ${email_list}
do
	file_name="$(${OPENSSL} rand -base64 32 | ${TR} -cd 'a-zA-Z0-9' | "${CUT}" -b 1-16 | "${TR}" '[:upper:]' '[:lower:]')"
	current_epoch_date="$(${DATE} +%s)"
	full_file_name="/var/www/html/ip-address-${file_name}-${current_epoch_date}.html"
	"${CP}" ${HOME}/webserver/configuration/authenticator/whitelist/ip-collector.html ${full_file_name}
	"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL_ORIGINAL}/g" ${full_file_name}
	"${CHOWN}" www-data:www-data ${full_file_name}
	"${CHMOD}" 644 ${full_file_name}
	website_url="https://${WEBSITE_URL}/ip-address-${file_name}.html"
	message="<!DOCTYPE html> <html> <body> <h1>IP address authorisation form for ${WEBSITE_URL_ORIGINAL}</h1> <p>From the SAME browser as you want to connect from (your phone broswer might have a different ip address to your laptop if one is on WIFI and one is on 5G go to www.whatsmyip.com and enter the IPV4 IP address in the form that appears when you click the link below. Cheers. This link will be valid for 30 minutes before being deleted. </p> <a href='"${website_url}"'>Enable Your IP Address</a> </body> </html>"
	"${send_email_script}" "Authenticated IP claim request for ${WEBSITE_URL_ORIGINAL}" "${message}" MANDATORY ${email_address} "HTML" "AUTHENTICATION"
	"${SED}" -i "/${email_address}$/d" ${HOME}/runtime/authenticator/authentication-emails.dat
	"${sync_to_datastore_script}" "whitelist-emailed-links" "/var/www/html" "${datastore_scope}"
done
