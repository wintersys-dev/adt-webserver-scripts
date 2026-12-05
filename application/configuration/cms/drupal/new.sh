#!/bin/sh
#: Name:        new.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (new.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       new.sh [options]
#:              new.sh [-h|--help]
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
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"

set -x

if [ ! -d ${HOME}/logs/drupal_configuration ]
then
	"${MKDIR}" -p ${HOME}/logs/drupal_configuration
fi

log_file="drupal_configuration_out"
err_file="drupal_configuration_err"

if [ ! -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/drupal_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/drupal_configuration/${err_file}"
fi

#exec 1>>${HOME}/logs/drupal_configuration/${log_file}
#exec 2>>${HOME}/logs/drupal_configuration/${err_file}

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/web"
fi

if [ -f ${webroot_directory}/web/sites/default/default.settings.php ]
then
	"${CP}" ${webroot_directory}/web/sites/default/default.settings.php /var/www/html/settings.php.default
	"${CHOWN}" www-data:www-data /var/www/html/settings.php.default
fi

config_file="$(${GREP} "^CONFIG_FILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file}" = "" ]
then
	config_file="/var/www/html/settings.php"
fi

if [ -f ${webroot_directory}/web/sites/default/settings.php ]
then
	"${RM}" ${webroot_directory}/web/sites/default/settings.php
fi

if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix="adt$(${TR} -dc a-z0-9 </dev/urandom | ${HEAD} -c 5; ${ECHO})_"
	"${ECHO}" ${dbprefix} > /var/www/html/dbp.dat
	"${CHOWN}" www-data:www-data /var/www/html/dbp.dat
	"${CHMOD}" 600 /var/www/html/dbp.dat
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
fi

DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
fi

username="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:username" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')_notls"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"
database="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:database" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"
collation="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:collation" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	website_username="$(${GREP} "WEBSITE_USERNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}' | "${AWK}" '{print $1}')"
	website_password="$(${GREP} "WEBSITE_PASSWORD:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}' | "${AWK}" '{print $1}')"
	"${CP}" /var/www/html/settings.php.default ${webroot_directory}/web/sites/default/settings.php
	"${CHOWN}" www-data:www-data ${webroot_directory}/web/sites/default/settings.php
	"${DRUSH}" si --no-interaction --db-url="mysql://${username}:${password}@${HOST}:${DB_PORT}/${database}?module=mysql#${dbprefix} --sites-subdir=${webroot_directory}/web"
	"${DRUSH}" cr
	"${DRUSH}" user:create ${website_username} --password="${website_password}"
	"${DRUSH}" user:role:add "administrator" "${website_username}"
	"${GREP}" "ADDITIONAL_SETTING:" ${HOME}/runtime/application.dat | "${AWK}" -F':' '{print $NF}' >> ${webroot_directory}/web/sites/default/settings.php
	"${CHOWN}" www-data:www-data ${webroot_directory}/web/sites/default/files
fi
