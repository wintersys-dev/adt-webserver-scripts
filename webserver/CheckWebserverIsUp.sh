#!/bin/sh
#: Name:        CheckWebserverIsUp.sh
#: Purpose:     Check if the webserver is running and if it isn't try and start it
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       CheckWebserverIsUp.sh [options]
#:              CheckWebserverIsUp.sh [-h|--help]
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
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
restart_webserver_script="${HOME}/webserver/RestartWebserver.sh"
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
get_ip_script="${HOME}/utilities/processing/GetIP.sh"
put_to_datastore_script="${HOME}/services/datastore/config/wrapper/PutToDatastore.sh"

export HOME="$(cat /home/homedir.dat)"

if [ ! -f ${HOME}/runtime/WEBSERVER_READY ]
then
	exit
fi

if [ "$(${HOSTNAME} | ${GREP} "\-auth-")" != "" ]
then
	WEBSITE_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"
else
	WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
fi

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
APPLICATION_LANGUAGE="$("${extract_config_value_script}" 'APPLICATIONLANGUAGE')"

online="1"
probe_file="adt-probe.html"

# We don't want to be up if we are not secure
if [ ! -f ${HOME}/ssl/live/${WEBSITE_URL}/fullchain.pem ] || [ ! -f ${HOME}/ssl/live/${WEBSITE_URL}/privkey.pem ]
then
	online="0"
fi

if [ "${APPLICATION_LANGUAGE}" = "PHP" ]
then
	probe_file="adt-probe.php"
	if [ "$("${CURL}" --insecure "https://localhost:443/${probe_file}" 2>/dev/null | "${GREP}" 'ALIVE')" = "" ]
	then
		"${run_service_command_script}" php${PHP_VERSION}-fpm restart
		if [ "$("${CURL}" --insecure "https://localhost:443/${probe_file}" 2>/dev/null | "${GREP}" 'ALIVE')" != "ALIVE" ]
		then
			online="0"
		else
			online="2"
		fi
	fi
fi

if [ "$("${CURL}" --insecure "https://localhost:443/${probe_file}" 2>/dev/null | "${GREP}" 'ALIVE')" = "" ] && [ "${online}" = "0" ]
then
	"${restart_webserver_script}"
	if [ "$("${CURL}" --insecure "https://localhost:443/${probe_file}" 2>/dev/null | "${GREP}" 'ALIVE')" != "ALIVE" ]
	then
		online="0"
	else
		online="2"
	fi
fi

if [ ! -d ${HOME}/runtime/webserver_status_audit ]
then
	"${MKDIR}" -p ${HOME}/runtime/webserver_status_audit
fi

if [ "${online}" = "0" ]
then
	"${ECHO}" "$("${HOSTNAME}") is offline at $("${DATE}")" >> "${HOME}/runtime/webserver_status_audit/webserver_status.log"
fi

if [ "${online}" = "2" ]
then
	"${ECHO}" "$("${HOSTNAME}") is online at $("${DATE}")" >> "${HOME}/runtime/webserver_status_audit/webserver_status.log"
fi

if [ "${online}" = "1" ] && [ ! -f ${HOME}/runtime/BEEN_ONLINE ]
then
	if [ "$("$list_from_datastore_script" config INSTALLED_SUCCESSFULLY)" = "INSTALLED_SUCCESSFULLY" ]
	then
		private_ip="`"${get_ip_script}"`"
		"${put_to_datastore_script}" "config" "${private_ip}" "beenonline" "local" "no"
		if [ "$("$list_from_datastore_script" config "beenonline/*" | "${GREP}" -F "${private_ip}")" != "" ]
		then
			"${TOUCH}" ${HOME}/runtime/BEEN_ONLINE
		fi
	fi
fi
