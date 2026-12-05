#!/bin/sh
#: Name:        CheckServerAlive.sh
#: Purpose:     This script will check if a webserver is alive and responsive
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       CheckServerAlive.sh [options]
#:              CheckServerAlive.sh [-h|--help]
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

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
check_server_alive_script="${HOME}/utilities/status/CheckServerAlive.sh"

export HOME="$(cat /home/homedir.dat)"

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:None)" = "1" ]
then
	"${ECHO}" "ALIVE"
	exit
fi

config_file="$(${GREP} "^CONFIG_FILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file}" = "" ]
then
	config_file="/var/www/html/configuration.php"
fi

DB_U="$("${extract_config_value_script}" 'DBUSERNAME')"
DB_P="$("${extract_config_value_script}" 'DBPASSWORD')"
DB_N="$("${extract_config_value_script}" 'DBNAME')"

if [ "$(${ECHO} ${DB_U} | ${GREP} ':::')" != "" ]
then
	DB_U="$(${ECHO} ${DB_U} | ${AWK} -F':::' '{print $2}')"
fi

if [ "$(${ECHO} ${DB_P} | ${GREP} ':::')" != "" ]
then
	DB_P="$(${ECHO} ${DB_P} | ${AWK} -F':::' '{print $2}')"
fi

if [ "$(${GREP} -- "${DB_N}" ${config_file})" = "" ] || [ "$(${GREP} -- "${DB_P}" ${config_file})" = "" ] || [ "$(${GREP} -- "${DB_U}" ${config_file})" = "" ]
then
	exit
fi

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "0" ]
then
	"${check_server_alive_script}"
else
	"${ECHO}" "ALIVE"
fi
