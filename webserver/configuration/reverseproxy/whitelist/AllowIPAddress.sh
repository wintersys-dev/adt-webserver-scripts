#!/bin/sh
#: Name:        AllowIPAddress.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (AllowIPAddress.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       AllowIPAddress.sh [options]
#:              AllowIPAddress.sh [-h|--help]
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

ip_address="${1}"

VPC_IP_RANGE="$("${extract_config_value_script}" 'VPCIPRANGE')"
WEBSERVER_CHOICE="$("${extract_config_value_script}" 'WEBSERVERCHOICE')"

if [ ! -d ${HOME}/runtime/authenticator ]
then
	"${MKDIR}" -p ${HOME}/runtime/authenticator
fi

if [ "${WEBSERVER_CHOICE}" = "APACHE" ]
then
	if [ ! -f ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat ]
	then
		"${ECHO}" "Require ip ${VPC_IP_RANGE}" > ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		"${ECHO}" "Require ip 127.0.0.1" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
	fi
	"${ECHO}" "Require ip ${ip_address}" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
	"${ECHO}" "${ip_address}" >> ${HOME}/runtime/authenticator/processed_ipaddresses.dat
fi

if [ "${WEBSERVER_CHOICE}" = "NGINX" ]
then
	if [ ! -f ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat ]
	then
		"${ECHO}" "allow ${VPC_IP_RANGE};" > ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		"${ECHO}" "allow 127.0.0.1;" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		"${ECHO}" "deny all;" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
	fi
	"${SED}" -i "1s/^/allow ${ip_address};\n/" ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
	"${ECHO}" "${ip_address}" >> ${HOME}/runtime/authenticator/processed_ipaddresses.dat
fi

if [ "${WEBSERVER_CHOICE}" = "LIGHTTPD" ]
then
	"${CAT}" ${HOME}/runtime/authenticator/incoming_ipaddresses.dat > ${HOME}/runtime/authenticator/all_ips_whitelist.dat.$$
	"${CAT}" ${HOME}/runtime/authenticator/processed_ipaddresses.dat >> ${HOME}/runtime/authenticator/all_ips_whitelist.dat.$$
	"${AWK}" '!seen[$0]++' ${HOME}/runtime/authenticator/all_ips_whitelist.dat.$$ > ${HOME}/runtime/authenticator/all_ips_whitelist.dat
	"${RM}" ${HOME}/runtime/authenticator/all_ips_whitelist.dat.$$
	ip_addresses="$(${CAT} ${HOME}/runtime/authenticator/all_ips_whitelist.dat)"
	ip_addresses="$(${ECHO} ${ip_addresses} | ${SED} 's/ /|/g')"
	vpc="$(${ECHO} ${VPC_IP_RANGE} | ${CUT} -d. -f-3)\\."
	ip_addresses="${ip_addresses}|${vpc}|127.0.0.1"
	"${CP}" ${HOME}/webserver/configuration/reverseproxy/lighttpd/allowed-ips.tmpl ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat.$$
	"${SED}" -i "s;XXXXIP_ADDRESSESXXXX;${ip_addresses};" ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat.$$

	if [ ! -f  ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat ] || [ "$(${DIFF} ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat.$$ ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat)" != "" ]
	then
		# as close to atomic as possible
		"${MV}" ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat.$$ ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat

		if [ "$(${GREP} ${ip_address} /etc/lighttpd/lighttpd.conf)" != "" ]
		then
			"${ECHO}" "${ip_address}" >> ${HOME}/runtime/authenticator/processed_ipaddresses.dat
		fi
	fi
fi
