#!/bin/sh
#: Name:        InstallDrush.sh
#: Purpose:     This script will install drush
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallDrush.sh [options]
#:              InstallDrush.sh [-h|--help]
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

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
#install_drush_script="${HOME}/runtime/installedsoftware/InstallDrush.sh"

if [ "${1}" != "" ]
then
	buildos="${1}"
fi

if [ "${buildos}" = "" ]
then
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
else
	BUILDOS="${buildos}"
fi

count="0"
while [ ! -x /usr/sbin/drush ] && [ "${count}" -lt "5" ]
do
	webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
	cd ${webroot_directory}

	if [ "${BUILDOS}" = "ubuntu" ]
	then
		"${SUDO}" -u www-data /usr/local/bin/composer require drush/drush --no-interaction

		if [ -f ${webroot_directory}/vendor/bin/drush.php ]
		then
			"${ECHO}" "${CHMOD} 755 ${webroot_directory}/vendor/bin/drush.php"> "${DRUSH}"
			"${ECHO}" "${CHMOD} 755 ${webroot_directory}/vendor/drush/drush" >> "${DRUSH}"
			"${ECHO}" "${SUDO} -u www-data ${PHP} ${webroot_directory}/vendor/bin/drush.php \$@" >> "${DRUSH}"
			"${CHMOD}" 750 "${DRUSH}"
		fi
	fi

	if [ "${BUILDOS}" = "debian" ]
	then
		#temporary
		#   /usr/bin/sudo -u www-data /usr/local/bin/composer config allow-plugins true
		#######
		"${SUDO}" -u www-data /usr/local/bin/composer require drush/drush --no-interaction

		if [ -f ${webroot_directory}/vendor/bin/drush.php ]
		then
			"${ECHO}" "${CHMOD} 755 ${webroot_directory}/vendor/bin/drush.php"> "${DRUSH}"
			"${ECHO}" "${CHMOD} 755 ${webroot_directory}/vendor/drush/drush" >> "${DRUSH}"
			"${ECHO}" "${SUDO} -u www-data ${PHP} ${webroot_directory}/vendor/bin/drush.php \$@" >> "${DRUSH}"
			"${CHMOD}" 750 "${DRUSH}"
		fi
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/sbin/drush ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR drush" "I believe that drush hasn't installed correctly, please investigate" "ERROR"
#else
	#"${TOUCH}" "${install_drush_script}"
fi
