#!/bin/sh
#: Name:        GenerateAuthenticatorEmails.sh
#: Purpose:     This will remove any expired unique link QRcodes or client configs. Generate new QR codes based
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       GenerateAuthenticatorEmails.sh [options]
#:              GenerateAuthenticatorEmails.sh [-h|--help]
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

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
delete_from_datastore_script="${HOME}/services/datastore/operations/DeleteFromDatastore.sh"
sync_from_datastore_script="${HOME}/services/datastore/operations/SyncFromDatastore.sh"
sync_to_datastore_script="${HOME}/services/datastore/operations/SyncToDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

if [ ! -d ${HOME}/runtime/wire-guard/configs ]
then
	"${MKDIR}" -p ${HOME}/runtime/wire-guard/configs
fi


WEBSITE_URL_ORIGINAL="$("${extract_config_value_script}" 'WEBSITEURLORIGINAL')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
MULTI_REGION="$("${extract_config_value_script}" 'MULTIREGION')"
NO_REVERSE_PROXIES="$("${extract_config_value_script}" 'NOREVERSEPROXIES')"
NO_AUTHENTICATORS="$("${extract_config_value_script}" 'NOAUTHENTICATORS')"

datastore_scope="local"
if [ "${MULTI_REGION}" = "1" ]
then
	datastore_scope="distributed"
fi

dates="$(${FIND} /var/www/html | ${EGREP} "(client|qrcode)" | ${AWK} -F'-' '{print $5}' | "${SED}" 's/\..*$//g' | "${SED}" '/^$/d')"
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
		"${delete_from_datastore_script}" "wire-guard-emailed-links"  "${file}" "${datastore_scope}"
		"${RM}" ${link}
	done
fi

authenticator_no="$(${HOSTNAME} | ${AWK} -F'-' '{print $2}')"
sleep="$(${EXPR} ${authenticator_no} \* 10)"
"${SLEEP}" ${sleep}

"${sync_from_datastore_script}" "wire-guard" "${HOME}/runtime/wire-guard/configs"
"${sync_from_datastore_script}" "wire-guard-emailed-links" "/var/www/html"

email_addresses="$(${FIND} ${HOME}/runtime/wire-guard/configs -name "CLIENT_INTERFACE_GENERATED" -print | ${AWK} -F'/' '{print $8}' | "${XARGS}" -n1 | "${SORT}" -u | "${XARGS}")"
reverse_proxy_ips="$(${LS} ${HOME}/runtime/wire-guard/configs | ${GREP}  ".*\..*\..*\..*")"

client_configs="$(${FIND} ${HOME}/runtime/wire-guard -name "CLIENT_INTERFACE_GENERATED" -print)"
no_client_configs="$(${ECHO} ${client_configs} | ${WC} -w)"
reverse_proxy_ip="$(${LS} ${HOME}/runtime/wire-guard/configs | ${GREP}  ".*\..*\..*\..*" | ${HEAD} -1)"
no_emails="$(${LS} ${HOME}/runtime/wire-guard/configs/${reverse_proxy_ip} | ${WC} -l)"

if [ "${NO_REVERSE_PROXIES}" -ne "$((no_client_configs / no_emails))" ]
then
	exit
fi

for email_address in ${email_addresses}
do
	notification_sent="0"
	for ip in ${reverse_proxy_ips}
	do
		if [ "${notification_sent}" = "0" ]
		then
			if [ -f ${HOME}/runtime/wire-guard/RESET_EMAIL_NOTIFICATION ]
			then
				"${RM}" ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/EMAIL_NOTIFICATION_SENT
				"${RM}" ${HOME}/runtime/wire-guard/RESET_EMAIL_NOTIFICATION
			fi

			if [ -f ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/EMAIL_NOTIFICATION_SENT ]
			then
				notification_sent="1"
				email_addresses="$(${ECHO} ${email_addresses} | ${SED} "s/${email_address}//g")"
				if [ "$(${ECHO} ${email_addresses} | ${SED} 's/ //g')" = "" ]
				then
					exit
				fi
			fi
		fi
	done
done

for client_config in ${client_configs}
do
	email_address="$(${ECHO} ${client_config} | ${AWK} -F'/' '{print $8}')"
	ip_address="$(${ECHO} ${client_config} | ${AWK} -F'/' '{print $7}')"

	if [ ! -d ${HOME}/runtime/wire-guard/client_configs/${email_address} ]
	then
		"${MKDIR}" -p ${HOME}/runtime/wire-guard/client_configs/${email_address}
	fi

	client_config="$(${ECHO} ${client_config} | ${SED} 's/CLIENT_INTERFACE_GENERATED/client.conf/')"
	client_interface="$(${ECHO} ${client_config} | ${SED} 's/client.conf/client_interface.conf/')"
	client_peer="$(${ECHO} ${client_config} | ${SED} 's/client.conf/client_peer.conf/')"

	"${CAT}" ${client_interface} > ${client_config}
	"${CAT}" ${client_peer} >> ${client_config}

	"${CP}" ${client_config} ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf.${ip_address}

	"${GREP}" " Address " ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf.${ip_address} | "${AWK}" '{print $NF}' >> ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-addresses

	if [ ! -f ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master ]
	then
		"${CP}" ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf.${ip_address} ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master
		"${SED}" -i '/\[Peer\]/,$d' ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master
	fi

	"${SED}" -i '/\[Peer\]/,$!d' ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf.${ip_address}
	"${CAT}" ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf.${ip_address} >> ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master
done

addresses="$(${CAT} ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-addresses | ${SORT} | ${UNIQ} | ${TR} '\n' ' ')"

if [ -f ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master ]
then
	addresses="$(${ECHO} ${addresses} | ${SED} -e 's/ /, /g' -e 's/ $//g' -e 's/,$//g')"
	"${SED}" -i "s;.*Address.*;                        Address = ${addresses};g" ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master
fi

ordered_ips=$("${GREP}" AllowedIPs ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master | "${AWK}" '{print $NF}' | "${CUT}" -d '.' -f -2 | "${SED}" 's/10./10x./g')

count="1"
for ip in ${ordered_ips}
do
	"${SED}" -i "0,/10.${count}/ s/10.${count}/${ip}/" ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master
	count="$((count + 1))"
done

"${SED}" -i 's/10x/10/g' ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master

reverse_proxy_directories="$(${FIND} ${HOME}/runtime/wire-guard -name "CLIENT_INTERFACE_GENERATED" -print | ${SED} 's;/CLIENT_INTERFACE_GENERATED;;g')"

for directory in ${reverse_proxy_directories}
do
	"${CP}" ${HOME}/runtime/wire-guard/client_configs/${email_address}/client.conf-master ${directory}
done

if [ -f ${HOME}/runtime/wire-guard/configs/client.conf-master ]
then
	"${RM}" ${HOME}/runtime/wire-guard/configs/client.conf-master
fi

"${RM}" ${HOME}/runtime/wire-guard/client_configs/${email_address}/*

for email_address in ${email_addresses}
do
	for ip in ${reverse_proxy_ips}
	do
		if [ -f ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/client.conf-master ]
		then
			"${QRENCODE}" -t png -o ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/qrcode.png -r ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/client.conf-master
		fi
	done
done

for email_address in ${email_addresses}
do
	reverse_proxy_ips="$(${LS} ${HOME}/runtime/wire-guard/configs)"
	ip="$(${ECHO} ${reverse_proxy_ips} | ${XARGS} shuf -n1 -e)"
	reverse_proxy_ips="$(${ECHO} ${reverse_proxy_ips} | ${SED} "s/${ip}//g")"
	ips="${ip} $(${ECHO} ${reverse_proxy_ips} | ${XARGS} shuf -n1 -e | ${SED} 's/  / /g')"

	for ip in ${ips}
	do
		if [ -f ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/qrcode.png ]
		then
			current_epoch_date="$(${DATE} +%s)"
			file_name="$(${OPENSSL} rand -base64 32 | ${TR} -cd 'a-zA-Z0-9' | "${CUT}" -b 1-16 | "${TR}" '[:upper:]' '[:lower:]')"
			file_name_qrcode="qrcode-${file_name}-${email_address}-${current_epoch_date}.png"
			full_file_name_qrcode="/var/www/html/${file_name_qrcode}"
			"${CP}" ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/qrcode.png ${full_file_name_qrcode}
			file_name_html="client-${file_name}-${email_address}-${current_epoch_date}.html"
			full_file_name_html="/var/www/html/${file_name_html}"
			"${CP}" ${HOME}/webserver/configuration/authenticator/wire-guard/client_peer_template.html ${full_file_name_html}
			"${SED}" -i -e "/XXXXCLIENT_PEERXXXX/{r ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/client.conf-master" -e 'd}' ${full_file_name_html}

			if [ ! -f /var/www/html/txtstyle.css ]
			then
				"${ECHO}" "html, body {font-family:Helvetica, Arial, sans-serif}" > /var/www/html/txtstyle.css
			fi

			"${CHMOD}" 600 ${full_file_name_qrcode}
			"${CHMOD}" 600 ${full_file_name_html}
			"${CHOWN}" www-data:www-data /var/www/html/*

			qrcode_url="https://${WEBSITE_URL}/${file_name_qrcode}"
			client_url="https://${WEBSITE_URL}/${file_name_html}"
			count="$((count + 1))"

			"${sync_to_datastore_script}" "wire-guard-emailed-links" "/var/www/html" "${datastore_scope}"

			message="<!DOCTYPE html> <html> <body> <h1>Wireguard authorisation for ${WEBSITE_URL_ORIGINAL}</h1> <p>Click the below link in order to authorise your wireguard access for ${WEBSITE_URL_ORIGINAL} </p> <a href='"${qrcode_url}"'>View Your Wireguard QR Code</a> <br> <a href='"${client_url}"'>View Your Wireguard Client Configuration File</a>  <br><br>  These links will be accessible for half an hour and can only be issued once. If you require your wireguard configuration to be reissued please contact your administrator.</body> </html>"
		fi
	done
	"${send_email_script}" "Wireguard authorisation for ${WEBSITE_URL_ORIGINAL}" "${message}" "MANDATORY" "${email_address}" "HTML" "AUTHENTICATION"

	if [ "$?" = "0" ]
	then
		for ip in $("${LS}" ${HOME}/runtime/wire-guard/configs | "${GREP}"  ".*\..*\..*\..*")
		do
			"${TOUCH}" ${HOME}/runtime/wire-guard/configs/${ip}/${email_address}/EMAIL_NOTIFICATION_SENT
		done
	fi
done

"${sync_to_datastore_script}" "wire-guard" "${HOME}/runtime/wire-guard/configs/" "${datastore_scope}"
