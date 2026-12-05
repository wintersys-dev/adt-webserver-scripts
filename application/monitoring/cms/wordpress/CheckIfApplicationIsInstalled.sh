#!/bin/sh
#: Name:        CheckIfApplicationIsInstalled.sh
#: Purpose:     On the build machine you can set directories and files corresponding to wordpress that this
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

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
install_wpcli_script="${HOME}/installation/InstallWPCLI.sh"

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ -f /var/www/html/wr.dat ]
then
	archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"
fi

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ "${archived_directory}" != "" ]
then
	webroot_directory="${archived_webroot_directory}"
fi

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/wordpress"
fi
installed="1"
if [ "$("${check_config_value_script}" APPLICATION:wordpress)" = "1" ]
then
	directories="$(${GREP} "^APPLICATION_INTEGRITY_DIRECTORIES" ${HOME}/runtime/application.dat | ${SED} 's/APPLICATION_INTEGRITY_DIRECTORIES://g' | "${SED}" 's/:/ /g')"
	for directory in ${directories}
	do
		if [ ! -d ${webroot_directory}/${directory} ]
		then
			installed="0"
		fi
	done

	files="$(${GREP} "^APPLICATION_INTEGRITY_FILES" ${HOME}/runtime/application.dat | ${SED} 's/APPLICATION_INTEGRITY_FILES://g' | "${SED}" 's/:/ /g')"
	for file in ${files}
	do
		if [ ! -f ${webroot_directory}/${file} ]
		then
			installed="0"
		fi
	done

	if [ ! -x /usr/local/bin/wp ]
	then
		BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
		"${install_wpcli_script}" ${BUILDOS}
	fi

	if [ ! -x /usr/local/bin/wp ]
	then
		installed="0"
	fi
fi

"${ECHO}" "APPLICATION_INSTALLED:${installed}"
