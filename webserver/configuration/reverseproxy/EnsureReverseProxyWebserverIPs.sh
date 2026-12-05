#!/bin/sh
#: Name:        EnsureReverseProxyWebserverIPs.sh
#: Purpose:     This will remove a webserver IP address from the current list of active
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       EnsureReverseProxyWebserverIPs.sh [options]
#:              EnsureReverseProxyWebserverIPs.sh [-h|--help]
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
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
add_new_ip_to_reverse_proxy_ip_list_script="${HOME}/webserver/configuration/reverseproxy/AddNewIPToReverseProxyIPList.sh"
reload_webserver_script="${HOME}/webserver/ReloadWebserver.sh"

WEBSITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME')"
webserver_ip_removed="no"

if [ -f /etc/apache2/sites-available/${WEBSITE_NAME} ]
then
	if [ "$(${GREP} 'BalancerMember.*443' /etc/apache2/sites-available/${WEBSITE_NAME})" != "" ]
	then
		reverse_proxy_live_ips="$(${GREP} 'BalancerMember.*443' /etc/apache2/sites-available/${WEBSITE_NAME}.conf | "${SED}" -e 's;BalancerMember.*//;;g' -e 's/:443.*//g')"
		webserver_live_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"

		ips_to_remove=""
		for ip in ${reverse_proxy_live_ips}
		do
			if [ "$(${ECHO} ${webserver_live_ips} | ${GREP} ${ip})" = "" ] || [ "$(${CURL} -s -m 20 --insecure -I "https://${ip}:443" 2>&1 | ${GREP} "HTTP" | ${GREP} -E "200|301|302|303")" = "" ]
			then
				"${SED}" -i "/${ip}/d" /etc/apache2/sites-available/${WEBSITE_NAME}
				webserver_ip_removed="yes"
			fi
		done
	fi
fi

if [ -f /etc/nginx/sites-available/${WEBSITE_NAME} ]
then
	if [ "$(${GREP} 'server.*443' /etc/nginx/sites-available/${WEBSITE_NAME})" != "" ]
	then
		reverse_proxy_live_ips="$(${GREP} 'server.*443' /etc/nginx/sites-available/${WEBSITE_NAME} | "${SED}" -e 's/.*server //g' -e 's/:443.*//g')"
		webserver_live_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"

		ips_to_remove=""
		for ip in ${reverse_proxy_live_ips}
		do
			if [ "$(${ECHO} ${webserver_live_ips} | ${GREP} ${ip})" = "" ] || [ "$(${CURL} -s -m 20 --insecure -I "https://${ip}:443" 2>&1 | ${GREP} "HTTP" | ${GREP} -E "200|301|302|303")" = "" ]
			then
				"${SED}" -i "/${ip}/d" /etc/nginx/sites-available/${WEBSITE_NAME}
				webserver_ip_removed="yes"
			fi
		done
	fi
fi

if [ -f /etc/lighttpd/lighttpd.conf ]
then
	if [ "$(${GREP} 'server.*443' /etc/lighttpd/lighttpd.conf)" != "" ]
	then
		reverse_proxy_live_ips="$(${GREP} 'host.*port' /etc/lighttpd/lighttpd.conf | "${AWK}" '{print $4}' | "${SED}" -e 's/\"//g' -e 's/,//g')"
		webserver_live_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"

		ips_to_remove=""
		for ip in ${reverse_proxy_live_ips}
		do
			if [ "$(${ECHO} ${webserver_live_ips} | ${GREP} ${ip})" = "" ] || [ "$(${CURL} -s -m 20 --insecure -I "https://${ip}:443" 2>&1 | ${GREP} "HTTP" | ${GREP} -E "200|301|302|303")" = "" ]
			then
				"${SED}" -i "/${ip}/d"  /etc/lighttpd/lighttpd.conf
				webserver_ip_removed="yes"
				"${SED}" -i "s/80 )$/80 ),/g" /etc/lighttpd/lighttpd.conf
				"${SED}" -zEi '$ s/(.*),/\1/' /etc/lighttpd/lighttpd.conf
			fi
		done
	fi
fi

"${add_new_ip_to_reverse_proxy_ip_list_script}"

if [ "${webserver_ip_removed}" = "yes" ]
then
	"${reload_webserver_script}"
fi
