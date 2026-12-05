#!/bin/sh
#: Name:        ReloadWebserver.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ReloadWebserver.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ReloadWebserver.sh [options]
#:              ReloadWebserver.sh [-h|--help]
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

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

if [ "$(${HOSTNAME} | ${GREP} "\-auth-")" != "" ]
then
	WEBSITE_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"
else
	WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
fi
#Prevent ourselves even trying to reload of we are not secure
if [ ! -f ${HOME}/ssl/live/${WEBSITE_URL}/fullchain.pem ] || [ ! -f ${HOME}/ssl/live/${WEBSITE_URL}/privkey.pem ]
then
	exit
fi

WEBSERVER_CHOICE="$("${extract_config_value_script}" 'WEBSERVERCHOICE')"

if [ "${WEBSERVER_CHOICE}" = "NGINX" ]
then
	"${run_service_command_script}" nginx reload

fi
if [ "${WEBSERVER_CHOICE}" = "APACHE" ]
then
	"${run_service_command_script}" "apache2 " reload
fi
if [ "${WEBSERVER_CHOICE}" = "LIGHTTPD" ]
then
	"${run_service_command_script}" lighttpd reload
fi
