#!/bin/sh
#: Name:        InstallVirginApplication.sh
#: Purpose:     This script will obtain and extract the sourcecode for drupal into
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

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
install_composer_script="${HOME}/installation/InstallComposer.sh"
install_drush_script="${HOME}/installation/InstallDrush.sh"

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/drupal"
fi

verify_php_version ()
{
	if [ -f ${webroot_directory}/composer.lock ]
	then
		minimum_required_php_version="$(${GREP} '"php":' ${webroot_directory}/composer.lock | "${GREP}" '>=' | "${CUT}" -d'"' -f4 | "${SED}" 's/.*=//g' | "${AWK}"  -F'.' 'BEGIN{OFS="."} {print $1,$2}' | "${SED}" 's/\.//g' | "${SORT}" -n | "${TAIL}" -1)"

		if [ "${minimum_required_php_version}" != "" ]
		then
			minimum_required_php_version="$(${ECHO} ${minimum_required_php_version} | ${CUT} -c1-1).$(${ECHO} ${minimum_required_php_version} | ${CUT} -c2-2)"

			if [ "$(${ECHO} ${PHP_VERSION} | ${SED} 's/\.//g')" -lt "$("${ECHO}" ${minimum_required_php_version} | "${SED}" 's/\.//g')" ]
			then
				"${ECHO}" "Your PHP_VERSION is ${PHP_VERSION} and the minimum PHP version is set to ${minimum_required_php_version}"
				exit
			fi
		fi
	fi

}

"${RM}" -r /var/www/*
"${CHOWN}" www-data:www-data /var/www

if [ ! -d /var/www/outside_webroot/tmp ]
then
	"${MKDIR}" -p /var/www/outside_webroot/tmp
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/tmp
fi

if [ "$(${GREP} "^APPLICATION_TYPE:drupal" ${HOME}/runtime/application.dat)" != "" ]
then
	cd ${HOME}
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
	"${install_composer_script}" ${BUILDOS}
	drupal_version="$(${GREP} "^DRUPAL_VERSION:" ${HOME}/runtime/application.dat | ${SED} 's/^DRUPAL_VERSION://g')"
	"${SUDO}" -u www-data /usr/local/bin/composer create-project ${drupal_version} ${webroot_directory} --no-interaction --no-install
	verify_php_version
	cd ${webroot_directory}
	"${SUDO}" -u www-data /usr/local/bin/composer install
	"${install_drush_script}" ${BUILDOS}
	cd ${HOME}
	"${ECHO}" "DRUPAL" > /var/www/html/dbt.dat
	"${ECHO}" "success"

elif [ "$(${GREP} "^APPLICATION_TYPE:cms" ${HOME}/runtime/application.dat)" != "" ]
then
	cd ${HOME}
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
	"${install_composer_script}" ${BUILDOS}
	cms_version="$(${GREP} "^CMS_VERSION:" ${HOME}/runtime/application.dat | ${SED} 's/^CMS_VERSION://g')"
	"${SUDO}" -u www-data /usr/local/bin/composer create-project ${cms_version} ${webroot_directory} --no-interaction --no-install
	verify_php_version
	cd ${webroot_directory}
	"${SUDO}" -u www-data /usr/local/bin/composer install
	#this is needed for CMS version 1
	#  ${HOME}/installation/InstallDrush.sh ${BUILDOS}

	if [ -f ${webroot_directory}/vendor/bin/drush.php ]
	then
		"${ECHO}" "${CHMOD} 755 ${webroot_directory}/vendor/bin/drush.php"> "${DRUSH}"
		"${ECHO}" "${CHMOD} 755 ${webroot_directory}/vendor/drush/drush" >> "${DRUSH}"
		"${ECHO}" "${PHP} ${webroot_directory}/vendor/bin/drush.php \$@" >> "${DRUSH}"
		"${CHMOD}" 750 "${DRUSH}"
	fi

	cd ${HOME}
	"${ECHO}" "CMS_DRUPAL" > /var/www/html/dbt.dat
	"${ECHO}" "success"
fi
