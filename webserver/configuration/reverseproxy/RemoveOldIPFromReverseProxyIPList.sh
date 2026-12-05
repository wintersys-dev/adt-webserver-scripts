#!/bin/sh
#: Name:        RemoveOldIPFromReverseProxyIPList.sh
#: Purpose:     This will remove a webserver IP address from the current list of active
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       RemoveOldIPFromReverseProxyIPList.sh [options]
#:              RemoveOldIPFromReverseProxyIPList.sh [-h|--help]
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

if [ -f /etc/apache2/sites-available/${WEBSITE_NAME} ]
then
	active_webserver_ips="$(${GREP} BalancerMember /etc/apache2/sites-available/${WEBSITE_NAME} | ${AWK} -F'/' '{print $NF}' | "${AWK}" -F':' '{print $1}')"
	webserver_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"

	for ip in ${active_webserver_ips}
	do
		if [ "$(${ECHO} ${webserver_ips} | ${GREP} ${ip})" = "" ]
		then
			"${SED}" -i "/${ip}/d" /etc/apache2/sites-available/${WEBSITE_NAME}
			"${reload_webserver_script}"
		fi
	done
fi

if [ -f /etc/nginx/sites-available/${WEBSITE_NAME} ]
then
	active_webserver_ips="$(${GREP} "server.*443;$" /etc/nginx/sites-available/${WEBSITE_NAME} | ${AWK} '{print $NF}' | "${AWK}" -F':' '{print $1}')"
	webserver_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"

	for ip in ${active_webserver_ips}
	do
		if [ "$(${ECHO} ${webserver_ips} | ${GREP} ${ip})" = "" ]
		then
			"${SED}" -i "/${ip}/d" /etc/nginx/sites-available/${WEBSITE_NAME}
			"${reload_webserver_script}"
		fi
	done
fi

if [ -f /etc/lighttpd/lighttpd.conf ]
then
	active_webserver_ips="$(${GREP} '.*host.*port.*' /etc/lighttpd/lighttpd.conf | "${AWK}" -F'\"' '{print $4}')"
	webserver_ips="$("${list_from_datastore_script}" "config" "webserverips/*")"

	for ip in ${active_webserver_ips}
	do
		if [ "$(${ECHO} ${webserver_ips} | ${GREP} ${ip})" = "" ]
		then
			"${SED}" -i "/${ip}/d" /etc/lighttpd/lighttpd.conf
			"${reload_webserver_script}"
		fi
	done
fi
