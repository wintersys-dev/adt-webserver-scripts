#!/bin/sh
#: Name:        SelectHeadFile.sh
#: Purpose:     This script will initialise the application configuration
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SelectHeadFile.sh [options]
#:              SelectHeadFile.sh [-h|--help]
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
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"

export HOME="$(cat /home/homedir.dat)"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"

select_head_file_script="${HOME}/application/configuration/cms/${APPLICATION}/SelectHeadFile.sh"
select_head_file_script_2="${HOME}/application/configuration/3rd-party/${APPLICATION}/SelectHeadFile.sh"

if [ "$("${check_config_value_script}" APPLICATIONLANGUAGE:HTML)" = "1" ]
then
	"${ECHO}" "index.html"
elif [ -d ${HOME}/application/configuration/cms/${APPLICATION} ]
then
	"${select_head_file_script}"
elif [ -d ${HOME}/application/configuration/3rd-party/${APPLICATION} ]
then
	"${select_head_file_script_2}"
fi

#export HOME="$(/bin/cat /home/homedir.dat)"
#APPLICATION="$(${HOME}/utilities/config/ExtractConfigValue.sh 'APPLICATION')"

#if ( [ -d ${HOME}/application/configuration/cms/${APPLICATION} ] )
#then#
#	dir="cms"
#fi

#if ( [ "$(${HOME}/utilities/config/CheckConfigValue.sh APPLICATIONLANGUAGE:HTML)" = "1" ] )
#then#
#	echo "index.html"
#else#
#	for applicationdir in $(/bin/ls -d ${HOME}/application/configuration/${dir}/*/)
#	do
#		applicationname="$(/bin/echo ${applicationdir} | /bin/sed 's/\/$//' | /usr/bin/awk -F'/' '{print $NF}')"
#		if ( [ "$(${HOME}/utilities/config/CheckConfigValue.sh APPLICATION:${applicationname})" = "1" ] )
#		then
#			. ${applicationdir}SelectHeadFile.sh
#		fi
#	done
#fi
