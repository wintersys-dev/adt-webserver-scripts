#!/bin/sh
#: Name:        AddNewIPToReverseProxyIPList.sh
#: Purpose:     This will add a webserver UP address to  the current list of active
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       AddNewIPToReverseProxyIPList.sh [options]
#:              AddNewIPToReverseProxyIPList.sh [-h|--help]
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
reload_webserver_script="${HOME}/webserver/ReloadWebserver.sh"

WEBSITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME')"

webserver_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"
updated="0"

for webserver_ip in ${webserver_ips}
do
	if [ -f /etc/apache2/sites-available/${WEBSITE_NAME} ]
	then
		if [ "$(${GREP} ${webserver_ip} /etc/apache2/sites-available/${WEBSITE_NAME})" = "" ]
		then
			if [ "$("${list_from_datastore_script}" "config" "beingbuiltips/${webserver_ip}")" = "" ]
			then
				if [ "$(${CURL} -m 2 --insecure -I 'https://'${webserver_ip}':443/index.php' 2>&1 | "${GREP}" 'HTTP' | "${GREP}" -w '200\|301\|302\|303')" != "" ]
				then
					node_no="$(${GREP} "BalancerMember" /etc/apache2/sites-available/${WEBSITE_NAME} | ${WC} -l)"
					node_no="$((node_no + 1))"
					"${SED}" -i "/xxxxWEBSERVERIPHTTPSxxxx/a         BalancerMember https://${webserver_ip}:443 route=node${node_no}" /etc/apache2/sites-available/${WEBSITE_NAME}
					updated="1"
				fi
			fi
		fi
	fi

	if [ -f /etc/nginx/sites-available/${WEBSITE_NAME} ]
	then
		if [ "$(${GREP} ${webserver_ip} /etc/nginx/sites-available/${WEBSITE_NAME})" = "" ]
		then
			if [ "$("${list_from_datastore_script}" "config" "beingbuiltips/${webserver_ip}")" = "" ]
			then
				if [ "$(${CURL} -m 2 --insecure -I 'https://'${webserver_ip}':443/index.php' 2>&1 | "${GREP}" 'HTTP' | "${GREP}" -w '200\|301\|302\|303')" != "" ]
				then
					"${SED}" -i "/xxxxWEBSERVERIPHTTPSxxxx/a         server ${webserver_ip}:443;" /etc/nginx/sites-available/${WEBSITE_NAME}
					updated="1"
				fi
			fi
		fi
	fi

	if [ -f /etc/lighttpd/lighttpd.conf ]
	then
		if [ "$(${GREP} ${webserver_ip} /etc/lighttpd/lighttpd.conf)" = "" ]
		then
			if [ "$("${list_from_datastore_script}" "config" "beingbuiltips/${webserver_ip}")" = "" ]
			then
				if [ "$(${CURL} -m 2 --insecure -I 'https://'${webserver_ip}':443/index.php' 2>&1 | "${GREP}" 'HTTP' | "${GREP}" -w '200\|301\|302\|303')" != "" ]
				then
					"${SED}" -i '/xxxxWEBSERVERIPHTTPSxxxx/a          ( "host" => "'${webserver_ip}'", "port" => 80 )' /etc/lighttpd/lighttpd.conf
					"${SED}" -i "s/80 )$/80 ),/g" /etc/lighttpd/lighttpd.conf
					"${SED}" -zEi '$ s/(.*),/\1/' /etc/lighttpd/lighttpd.conf
					updated="1"
				fi
			fi
		fi
	fi
done

if [ "${updated}" = "1" ]
then
	"${reload_webserver_script}"
fi
