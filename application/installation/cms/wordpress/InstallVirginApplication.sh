#!/bin/sh
#: Name:        InstallVirginApplication.sh
#: Purpose:     This script will obtain and extract the sourcecode for wordpress into
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallVirginApplication.sh [options]
#:              InstallVirginApplication.sh [-h|--help]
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
install_wpcli_script="${HOME}/installation/InstallWPCLI.sh"

set -x

BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
"${install_wpcli_script}" ${BUILDOS}

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/wordpress"
fi

if [ ! -d /var/www/html ]
then
	"${MKDIR}" -p /var/www/html
	"${CHOWN}" www-data:www-data /var/www/html
	"${CHMOD}" 777 /var/www/html
fi

if [ ! -d /var/www/outside_webroot/tmp ]
then
	"${MKDIR}" -p /var/www/outside_webroot/tmp
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/tmp
fi

wordpress_version="$(${GREP} "^WORDPRESS_VERSION:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${wordpress_version}" = "" ]
then
	wordpress_version="latest"
fi

wordpress_locale="$(${GREP} "^WORDPRESS_LOCALE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${wordpress_locale}" != "" ]
then
	wordpress_locale=" --locale=${wordpress_locale} "
fi

"${CHMOD}" 777 /var/www
"${CHOWN}" -R www-data:www-data /var/www
"${SUDO}" -u www-data /usr/local/bin/wp core download --version=${wordpress_version} --path=${webroot_directory} ${wordpress_locale} --force
"${CHMOD}" 755 /var/www
"${CHMOD}" 755 /var/www/html
