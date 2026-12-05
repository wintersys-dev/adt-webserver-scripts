#!/bin/sh
#: Name:        AreAssetsMounted.sh
#: Purpose:     Check if the assets directories are mounted - essential for integrity
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       AreAssetsMounted.sh [options]
#:              AreAssetsMounted.sh [-h|--help]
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

mounted=""

if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:0)" = "1" ] && [ "${mounted}" = "1" ]
then
	mounted="MOUNTED"
else
	assets_directories=""
	assets_directories="$(${GREP} "^WEBROOT_ASSET_DIRECTORIES:" ${HOME}/runtime/application.dat | ${SED} 's/WEBROOT_ASSET_DIRECTORIES://g' | "${SED}" 's/:/ /g')"
	mounted=""
	if [ "${assets_directories}" != "" ]
	then
		for directory in ${assets_directories}
		do
			mounted="MOUNTED"
			if [ "$(${MOUNT} | ${GREP} -P "/var/www/outside_webroot/${directory}(?=\s|$)")" = "" ] || [ ! -f /var/www/outside_webroot/${directory}/ASSETS_SUCCESSFULLY_MOUNTED_DO_NOT_REMOVE ]
			then
				mounted=""
			fi
		done
	else
		mounted="MOUNTED"
	fi
fi

"${ECHO}" ${mounted}
