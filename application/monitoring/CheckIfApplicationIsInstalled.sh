#!/bin/sh
#: Name:        CheckIfApplicationIsInstalled.sh
#: Purpose:     This will check if a recognised application has been installed
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       CheckIfApplicationIsInstalled.sh [options]
#:              CheckIfApplicationIsInstalled.sh [-h|--help]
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


export HOME="$(cat /home/homedir.dat)"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"

check_if_application_is_installed_script="${HOME}/application/monitoring/cms/${APPLICATION}/CheckIfApplicationIsInstalled.sh"
check_if_application_is_installed_script_2="${HOME}/application/monitoring/3rd-party/${APPLICATION}/CheckIfApplicationIsInstalled.sh"

if [ "${APPLICATION}" != "none" ]
then
	if [ -d ${HOME}/application/monitoring/cms/${APPLICATION} ]
	then
		"${check_if_application_is_installed_script}"
	elif [ -d ${HOME}/application/monitoring/3rd-party/${APPLICATION} ]
	then
		"${check_if_application_is_installed_script_2}"
	fi
	#	/bin/echo "APPLICATION_INSTALLED:${installed}"
else
	"${ECHO}" "APPLICATION_INSTALLED:1"
fi

#APPLICATION="$(${HOME}/utilities/config/ExtractConfigValue.sh 'APPLICATION')"

#if ( [ "${APPLICATION}" != "none" ] )
#then
#	for applicationdir in $(/bin/ls -d ${HOME}/application/monitoring/*/)
#	do
#		applicationname="$(/bin/echo ${applicationdir} | /bin/sed 's/\/$//' | /usr/bin/awk -F'/' '{print $NF}')"
#		if ( [ "$(${HOME}/utilities/config/CheckConfigValue.sh APPLICATION:${applicationname})" = "1" ] )
#		then
#			. ${applicationdir}CheckIfApplicationIsInstalled.sh
#		fi
#	done
#
#	/bin/echo "APPLICATION_INSTALLED:${installed}"
#else
#	/bin/echo "APPLICATION_INSTALLED:1"
#fi
