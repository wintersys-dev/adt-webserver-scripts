#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (InitialiseApplicationConfiguration.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InitialiseApplicationConfiguration.sh [options]
#:              InitialiseApplicationConfiguration.sh [-h|--help]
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
connect_to_remote_my_sql_script="${HOME}/utilities/remote/ConnectToRemoteMySQL.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

set -x

if [ ! -d ${HOME}/logs/ossn_configuration ]
then
	"${MKDIR}" -p ${HOME}/logs/ossn_configuration
fi

log_file="ossn_configuration_out"
err_file="ossn_configuration_err"

if [ -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/ossn_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/ossn_configuration/${err_file}"
fi

exec 1>>${HOME}/logs/ossn_configuration/${log_file}
exec 2>>${HOME}/logs/ossn_configuration/${err_file}

#Extract the value of the webroot directory from the application descriptor and if its not set, fall back to a default value
webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ -f /var/www/html/wr.dat ]
then
	archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"
fi

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ "${archived_webroot_directory}" != "" ]
then
	webroot_directory="${archived_webroot_directory}"
fi

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/ossn"
fi

if [ -f ${webroot_directory}/configurations/ossn.config.db.example.php ]
then
	"${CP}" ${webroot_directory}/configurations/ossn.config.db.example.php /var/www/html/ossn.config.db.php.default
	"${CHOWN}" www-data:www-data /var/www/html/ossn.config.db.php.default
fi

if [ -f ${webroot_directory}/configurations/ossn.config.site.example.php ]
then
	"${CP}" ${webroot_directory}/configurations/ossn.config.site.example.php /var/www/html/ossn.config.site.php.default
	"${CHOWN}" www-data:www-data /var/www/html/ossn.config.site.php.default
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

data_directory="$(${GREP} "^DATA_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ ! -d ${data_directory} ]
then
	"${MKDIR}" -p  ${data_directory}
	"${CHOWN}" www-data:www-data ${data_directory}
	"${CHMOD}" 750 ${data_directory}
fi

config_file="$(${GREP} "^CONFIG_FILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file}" = "" ]
then
	config_file="/var/www/outside_webroot/ossn.config.db.php"
fi

if [ -f ${config_file} ]
then
	"${RM}" ${config_file}
fi

if [ -L ${webroot_directory}/configurations/ossn.config.db.php ]
then
	"${RM}" ${webroot_directory}/configurations/ossn.config.db.php
fi

config_file_site="$(${GREP} "^CONFIG_FILE_SITE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file_site}" = "" ]
then
	config_file_site="/var/www/outside_webroot/ossn.site.db.php"
fi

if [ -f ${config_file_site} ]
then
	"${RM}" ${config_file_site}
fi

if [ -L ${webroot_directory}/configurations/ossn.config.site.php ]
then
	"${RM}" ${webroot_directory}/configurations/ossn.config.site.php
fi

# Make sure that the session save path directory is set and exists as sometimes this causes an issue if its not set correctly
session_save_path="$(${GREP} "^CONFIG_PHP_INI:" ${HOME}/runtime/application.dat | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"

if [ ! -d ${session_save_path} ]
then
	"${MKDIR}" -p ${session_save_path}
	"${CHOWN}" www-data:www-data ${session_save_path}
	"${CHMOD}" 770 ${session_save_path}
fi

dbprefix="ossn_"
"${ECHO}" "${dbprefix}" > /var/www/html/dbp.dat
"${CHOWN}" www-data:www-data /var/www/html/dbp.dat

#Find out where our database server is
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

tls_suffix="_notls"

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	tls_suffix=""
	"${CP}" ${HOME}/application/configuration/3rd-party/ossn/tls_enable.php ${HOME}/runtime/tls_enable.php

	PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION' | "${SED}" 's/\.//g')"

	#PHP 8.5 and above
	#Pdo\Mysql::ATTR_SSL_VERIFY_SERVER_CERT => true,
	#PHP 8.4 and below
	# \PDO::MYSQL_ATTR_SSL_VERIFY_SERVER_CERT => true

	if [ "${PHP_VERSION}" -ge "85" ]
	then
		"${SED}" -i '/XXXXPHP8.4_AND_DOWNXXXX/d' ${HOME}/runtime/tls_enable.php
		"${SED}" -i 's/XXXXPHP8.5_AND_UPXXXX//g' ${HOME}/runtime/tls_enable.php
	else
		"${SED}" -i '/XXXXPHP8.5_AND_UPXXXX/d' ${HOME}/runtime/tls_enable.php
		"${SED}" -i 's/XXXXPHP8.4_AND_DOWNXXXX//g' ${HOME}/runtime/tls_enable.php
	fi

	"${SED}" -i '/ATTR_SSL_CA/d' ${webroot_directory}/classes/OssnDatabase.php
	"${SED}" -i '/ATTR_SSL_VERIFY_SERVER_CERT/d' ${webroot_directory}/classes/OssnDatabase.php

	"${SED}" -i "/PDO::ATTR_EMULATE_PREPARES   => false,/ r ${HOME}/runtime/tls_enable.php" ${webroot_directory}/classes/OssnDatabase.php
	"${RM}" ${HOME}/runtime/tls_enable.php
fi

user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:user=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")${tls_suffix}"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
dbname="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:db=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
website_username="$(${GREP} "^WEBSITE_USERNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_password="$(${GREP} "^WEBSITE_PASSWORD:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
webmaster_email="$(${GREP} "^WEBMASTER_EMAIL:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ] && [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
then
	#Dirty cludge to fool the installation check
	WEBSERVER_CHOICE="$("${extract_config_value_script}" 'WEBSERVERCHOICE')"
	if [ "${WEBSERVER_CHOICE}" = "NGINX" ] || [ "${WEBSERVER_CHOICE}" = "LIGHTTPD" ]
	then
		"${SED}" -i 's;OssnInstallation::isApache;!OssnInstallation::isApache;' /var/www/html/ossn/installation/pages/check.php
	fi

	if [ ! -f ${webroot_directory}/configurations/ossn.config.db.php ] || [ ! -f ${webroot_directory}/configurations/ossn.config.site.php ]
	then
		while [ ! -f ${webroot_directory}/configurations/ossn.config.db.php ] || [ ! -f ${webroot_directory}/configurations/ossn.config.site.php ]
		do
			"${SLEEP}" 1
		done
	fi
else
	if [ -f /var/www/html/ossn.config.db.php.default ]
	then
		"${CP}" /var/www/html/ossn.config.db.php.default ${webroot_directory}/configurations/ossn.config.db.php
		"${CHOWN}" www-data:www-data ${webroot_directory}/configurations/ossn.config.db.php
		"${CHMOD}" 400 ${webroot_directory}/configurations/ossn.config.db.php
	fi

	if [ -f /var/www/html/ossn.config.site.php.default ]
	then
		"${CP}" /var/www/html/ossn.config.site.php.default ${webroot_directory}/configurations/ossn.config.site.php
		"${CHOWN}" www-data:www-data ${webroot_directory}/configurations/ossn.config.site.php
		"${CHMOD}" 400 ${webroot_directory}/configurations/ossn.config.site.php
	fi

	"${SED}" -i "s%<<host>>%${HOST}%" ${webroot_directory}/configurations/ossn.config.db.php
        "${SED}" -i "s%<<port>>%${DB_PORT}%" ${webroot_directory}/configurations/ossn.config.db.php
        "${SED}" -i "s%<<user>>%${user}%" ${webroot_directory}/configurations/ossn.config.db.php
        "${SED}" -i "s%<<password>>%${password}%" ${webroot_directory}/configurations/ossn.config.db.php
        "${SED}" -i "s%<<dbname>>%${dbname}%" ${webroot_directory}/configurations/ossn.config.db.php
        WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
        "${SED}" -i "s%<<siteurl>>%https://${WEBSITE_URL}/%" ${webroot_directory}/configurations/ossn.config.site.php
        "${SED}" -i "s%<<datadir>>%${data_directory}/%" ${webroot_directory}/configurations/ossn.config.site.php

        if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
        then
                sitename="$(${GREP} "^WEBSITE_NAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
                "${SED}" -i "s/<<sitename>>/${sitename}/" ${webroot_directory}/installation/sql/opensource-socialnetwork.sql
                owner_email="$(${GREP} "^WEBMASTER_EMAIL:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
                "${SED}" -i "s/<<owner_email>>/${owner_email}/" ${webroot_directory}/installation/sql/opensource-socialnetwork.sql
                notification_email="$(${GREP} "^WEBMASTER_EMAIL:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
                "${SED}" -i "s/<<notification_email>>/${notification_email}/" ${webroot_directory}/installation/sql/opensource-socialnetwork.sql
                "${CP}" ${HOME}/application/configuration/3rd-party/ossn/non-interactive.php ${HOME}/runtime/non-interactive.php
                "${SED}" -i "/^\$errors.*/ r ${HOME}/runtime/non-interactive.php" ${webroot_directory}/actions/administrator/settings/save/basic.php
                "${RM}" ${HOME}/runtime/non-interactive.php
                "${connect_to_remote_my_sql_script}" < ${webroot_directory}/installation/sql/opensource-socialnetwork.sql
                "${SED}" -i '0,/requirments/{s//account/}' ${webroot_directory}/installation/libraries/ossn.install.php
                "${CP}" ${HOME}/application/configuration/3rd-party/ossn/bootstrap_admin_user.php ${webroot_directory}/bootstrap_admin_user.php
                "${SED}" -i "s/XXXXWEBMASTER_USERNAMEXXXX/${website_username}/" ${webroot_directory}/bootstrap_admin_user.php
                "${SED}" -i "s;XXXXWEBMASTER_PASSWORDXXXX;${website_password};" ${webroot_directory}/bootstrap_admin_user.php
                "${SED}" -i "s/XXXXWEBMASTER_EMAILXXXX/${webmaster_email}/" ${webroot_directory}/bootstrap_admin_user.php
                cwd="$(${PWD})"
                cd ${webroot_directory}
                "${CP}" ${config_file} ${webroot_directory}/configurations/ossn.config.db.php && "${CHOWN}" www-data:www-data ${webroot_directory}/configurations/ossn.config.db.php
                "${CP}" ${config_file_site} ${webroot_directory}/configurations/ossn.config.site.php && "${CHOWN}" www-data:www-data ${webroot_directory}/configurations/ossn.config.site.php
                "${PHP}" ${webroot_directory}/bootstrap_admin_user.php
                "${RM}" ${webroot_directory}/bootstrap_admin_user.php
              #  /bin/rm ${webroot_directory}/configurations/ossn.config.db.php
              #  /bin/rm ${webroot_directory}/configurations/ossn.config.site.php
                cd ${cwd}
        fi
fi

#This is how we tell ourselves this is a the Open Source Social Network  application
"${ECHO}" "OSSN" > /var/www/html/dba.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat

#For ease of use we tell ourselves what database engine this webroot is associated with
if [ ! -f /var/www/html/dbe.dat ] || [ "$(${CAT} /var/www/html/dbe.dat)" = "" ]
then
        if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Maria)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Maria)" = "1" ]
        then
                "${ECHO}" "For your information this application requires Maria DB as its database" > /var/www/html/dbe.dat
        fi

        if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
        then
                "${ECHO}" "For your information this application requires MySQL as its database" > /var/www/html/dbe.dat
        fi

        if [ -f /var/www/html/dbe.dat ]
        then
                "${CHOWN}" www-data:www-data /var/www/html/dbe.dat
                "${CHMOD}" 600 /var/www/html/dbe.dat
        fi
fi

"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/wr.dat

if [ ! -f ${webroot_directory}/.htaccess ]
then
        "${SED}" -i 's/order allow,deny/Require all granted/g' ${webroot_directory}/installation/configs/htaccess.dist
        "${SED}" -i 's/deny from all//g' ${webroot_directory}/installation/configs/htaccess.dist
        "${CP}" ${webroot_directory}/installation/configs/htaccess.dist ${webroot_directory}/.htaccess
        "${CHOWN}" www-data:www-data ${webroot_directory}/.htaccess
        "${CHMOD}" 440 ${webroot_directory}/.htaccess
fi

if [ -f ${webroot_directory}/ossn.config.db.php ]
then
        "${MV}" ${webroot_directory}/ossn.config.db.php ${config_file}
fi

if [ -f ${webroot_directory}/ossn.config.site.php ]
then
        "${MV}" ${webroot_directory}/ossn.config.site.php ${config_file}
fi

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" != "1" ] && [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:baseline)" != "1" ]
then
        if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:0)" != "1" ]
        then
                assets_directories_to_link="$(${GREP} "^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" ${HOME}/runtime/application.dat | ${SED} 's/ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"
                for asset_directory in ${assets_directories_to_link}
                do
                        link_directory="${webroot_directory}/${asset_directory}"
                        outside_webroot_directory="/var/www/outside_webroot/${asset_directory}"

                        if [ -L ${link_directory} ]
                        then
                                "${UNLINK}" ${link_directory}
                        fi

                        if [ -d ${link_directory} ]
                        then
                                if [ ! -d ${outside_webroot_directory} ]
                                then
                                        "${MKDIR}" -p ${outside_webroot_directory}
                                fi
                                "${MV}" ${link_directory}/* ${outside_webroot_directory}
                                "${RM}" -r ${link_directory}
                        else
                                "${MKDIR}" -p ${outside_webroot_directory}
                        fi

                        "${CHOWN}" -R www-data:www-data ${outside_webroot_directory}
                        "${CHMOD}" 750 ${outside_webroot_directory}
                        "${LN}" -s ${outside_webroot_directory} ${link_directory}
                done
        fi
fi

directories="$(${GREP} "^DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" ${HOME}/runtime/application.dat | ${SED} 's/DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"
for directory in ${directories}
do
        if [ ! -d /var/www/outside_webroot/${directory} ]
        then
                "${MKDIR}" -p /var/www/outside_webroot/${directory}
                "${CHOWN}" www-data:www-data /var/www/outside_webroot/${directory}
                "${CHMOD}" 750 /var/www/outside_webroot/${directory}
        fi

        if [ -f ${webroot_directory}/${directory} ]
        then
                "${RM}" ${webroot_directory}/${directory}
        fi

        if [ -L ${webroot_directory}/${directory} ]
        then
                "${UNLINK}" ${webroot_directory}/${directory}
        fi

        "${LN}" -s /var/www/outside_webroot/${directory} ${webroot_directory}/${directory}
done

directories="$(${GREP} "^DIRECTORIES_OUTSIDE_WEBROOT:" ${HOME}/runtime/application.dat | ${SED} 's/DIRECTORIES_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"

for directory in ${directories}
do
        if [ ! -d /var/www/outside_webroot/${directory} ]
        then
                "${MKDIR}" -p /var/www/outside_webroot/${directory}
                "${CHOWN}" www-data:www-data /var/www/outside_webroot/${directory}
                "${CHMOD}" 750 /var/www/outside_webroot/${directory}
        fi
done

#As I said we expect all files that our outside of the webroot to be accessible and updatable by the user that the webserver is running as www-data
"${CHOWN}" -R www-data:www-data  /var/www/outside_webroot

#For ease of use we tell ourselves what database engine this webroot is associated with
if [ ! -f /var/www/html/dbe.dat ] || [ "$(${CAT} /var/www/html/dbe.dat)" = "" ]
then
        if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Maria)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Maria)" = "1" ]
        then
                "${ECHO}" "For your information this application requires Maria DB as its database" > /var/www/html/dbe.dat
        fi

        if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
        then
                "${ECHO}" "For your information this application requires MySQL as its database" > /var/www/html/dbe.dat
        fi

        if [ -f /var/www/html/dbe.dat ]
        then
                "${CHOWN}" www-data:www-data /var/www/html/dbe.dat
                "${CHMOD}" 600 /var/www/html/dbe.dat
        fi
fi

#/bin/echo "<?php require( '${config_file}' ); ?>" > ${webroot_directory}/configurations/ossn.config.db.php
"${MV}" ${webroot_directory}/configurations/ossn.config.db.php ${config_file}
"${LN}" -s ${config_file} ${webroot_directory}/configurations/ossn.config.db.php
"${CHOWN}" www-data:www-data ${config_file}
"${CHMOD}" 600 ${config_file}
"${PHP}" -ln ${config_file}

if [ "$?" = "0" ]
then
        "${CHMOD}" 600 ${config_file}
        "${CHOWN}" www-data:www-data ${config_file}
        "${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET

        if [ -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
        then
                "${RM}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
        fi
else
        "${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
fi

#/bin/echo "<?php require( '${config_file_site}' ); ?>" > ${webroot_directory}/configurations/ossn.config.site.php
"${MV}" ${webroot_directory}/configurations/ossn.config.site.php ${config_file_site}
"${LN}" -s ${config_file_site} ${webroot_directory}/configurations/ossn.config.site.php
"${CHOWN}" www-data:www-data ${config_file_site}
"${CHMOD}" 600 ${config_file_site}
"${PHP}" -ln ${config_file_site}

if [ "$?" = "0" ] && [ ! -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
        "${CHMOD}" 600 ${config_file_site}
        "${CHOWN}" www-data:www-data ${config_file_site}
        "${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET

        if [ -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
        then
                "${RM}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
        fi
else
        "${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
fi

if [ ! -f  ${HOME}/runtime/INITIAL_CONFIG_SET ]
then
        "${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy ossn configuration file to the live location during application initiation" "ERROR"
fi
