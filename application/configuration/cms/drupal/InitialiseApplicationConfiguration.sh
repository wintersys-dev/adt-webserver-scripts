#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     This script will generate a ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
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
get_ip_script="${HOME}/utilities/processing/GetIP.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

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

exec 1>>${HOME}/logs/drupal_configuration/${log_file}
exec 2>>${HOME}/logs/drupal_configuration/${err_file}

#Extract the value of the webroot directory from the application descriptor and if its not set, fall back to a default value
webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
webroot_subdirectory="$(${GREP} "^WEBROOT_SUBDIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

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
	webroot_directory="/var/www/html/drupal"
fi

#Take our own copy of the default configuration file which will still be available to work with on subsquent deployments when the
#installation folder is no longer available to work with
if [ -f ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php ]
then
	"${CP}" ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php /var/www/html/settings.php.default
	"${CHOWN}" www-data:www-data /var/www/html/settings.php.default
fi

#Create the standard ourside webroot folder which is used throughout the toolkit as the directory outside of the webroot where
#parts of the system that require dynamic access by users and admins are separated and secured away from the core system
if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

#Extract the configuration filename from the application descriptor and if its not available fallback to a default value
#This will be where the actual configuration.php file is stored and is linked to using a symlink from within the webroot
config_file="$(${GREP} "^CONFIG_FILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file}" = "" ]
then
	config_file="/var/www/outside_webroot/settings.php"
fi

if [ -f ${config_file} ]
then
	"${RM}" ${config_file}
fi

if [ -L ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php ]
then
	"${RM}" ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
fi

database_profile="$(${GREP} "^DATABASE_PROFILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

#In the case of a subsquent deployment it is expected that the database prefix will have been stored along with the application code
#in the webroot, but, if it isn virgin installation we will generate the database prefix for ourselves
if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix="adt$(${TR} -dc a-z0-9 </dev/urandom | ${HEAD} -c 5; ${ECHO})_"
	"${ECHO}" ${dbprefix} > /var/www/html/dbp.dat
	"${CHOWN}" www-data:www-data /var/www/html/dbp.dat
	"${CHMOD}" 600 /var/www/html/dbp.dat
fi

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

user_tls=""
database_credentials="${HOME}/application/configuration/cms/drupal/database_credentials_mysql.dat"
if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Maria)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Maria)" = "1" ]
then
	driver="mysql"
	database_credentials_file="${HOME}/application/configuration/cms/drupal/database_credentials_mysql.dat"
	if [ -f ${HOME}/runtime/DBaaS_CERT ]
	then
		"${CP}" ${HOME}/runtime/DBaaS_CERT /var/www/outside_webroot/DBaaS_CERT
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
		"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	fi
	tls_cert="/var/www/outside_webroot/DBaaS_CERT"  #has to be accessible from open_basedir
	verify_tls_cert="TRUE"

	if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" != "1" ]
	then
		if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" != "1" ]
		then
			if [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
			then
				tls_cert="TRUE"
			else
				tls_cert="''"
			fi
			verify_tls_cert="FALSE"
		fi
	fi
fi

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
then
	driver="mysql"
	database_credentials_file="${HOME}/application/configuration/cms/drupal/database_credentials_mysql.dat"
	if [ -f ${HOME}/runtime/DBaaS_CERT ]
	then
		"${CP}" ${HOME}/runtime/DBaaS_CERT /var/www/outside_webroot/DBaaS_CERT
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
		"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	fi
	tls_cert="/var/www/outside_webroot/DBaaS_CERT" #has to be accessible from open_basedir
	verify_tls_cert="TRUE"

	if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" != "1" ]
	then
		if [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
		then
			tls_cert="TRUE"
		else
			tls_cert="''"
		fi
		verify_tls_cert="FALSE"
	fi
fi

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
then
	driver="pgsql"
	database_credentials_file="${HOME}/application/configuration/cms/drupal/database_credentials_pgsql.dat"
fi

username="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:username" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')${user_tls}"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"
database="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:database" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"
collation="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:collation" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"

"${CP}" ${database_credentials_file} ${HOME}/runtime/database_credentials.dat

"${SED}" -i "s/XXXXDATABASE_NAMEXXXX/${database}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_USERNAMEXXXX/${username}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_PASSWORDXXXX/${password}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_HOSTXXXX/${HOST}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_PORTXXXX/${DB_PORT}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_DRIVERXXXX/${driver}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_PREFIXXXXX/${dbprefix}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXDATABASE_COLLATIONXXXX/${collation}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXTLS_CERTXXXX/${tls_cert}/" ${HOME}/runtime/database_credentials.dat
"${SED}" -i "s/XXXXVERIFY_TLS_CERTXXXX/${verify_tls_cert}/" ${HOME}/runtime/database_credentials.dat

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION' | "${SED}" 's/\.//g')"

#PHP 8.5 and above
#Pdo\Mysql::ATTR_SSL_VERIFY_SERVER_CERT => true,
#PHP 8.4 and below
# \PDO::MYSQL_ATTR_SSL_VERIFY_SERVER_CERT => true

if [ "${PHP_VERSION}" -ge "85" ]
then
	"${SED}" -i '/XXXXPHP8.4_AND_DOWNXXXX/d' ${HOME}/runtime/database_credentials.dat
	"${SED}" -i 's/XXXXPHP8.5_AND_UPXXXX//g' ${HOME}/runtime/database_credentials.dat
else
	"${SED}" -i '/XXXXPHP8.5_AND_UPXXXX/d' ${HOME}/runtime/database_credentials.dat
	"${SED}" -i 's/XXXXPHP8.4_AND_DOWNXXXX//g' ${HOME}/runtime/database_credentials.dat
fi

"${CP}" ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php  ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
"${CHOWN}" www-data:www-data ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
"${CAT}" ${HOME}/runtime/database_credentials.dat >>  ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
hash_salt="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:hash_salt" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}')"
"${SED}" -i "s%\$settings.*hash_salt.*;%\$settings['hash_salt'] = '"${hash_salt}"';%" ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
"${ECHO}" "\$settings['config_sync_directory'] = 'sites/default/files/sync';" >> ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
"${GREP}" "ADDITIONAL_SETTING:" ${HOME}/runtime/application.dat | "${AWK}" -F':' '{print $NF}' >> ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php

if [ ! -d ${webroot_directory}/private ]
then
	"${MKDIR}" -p ${webroot_directory}/private
	"${CHOWN}" -R www-data:www-data ${webroot_directory}/private
	"${CHMOD}" 750 ${webroot_directory}/private
fi

if [ ! -d ${webroot_directory}/${webroot_subdirectory}/sites/default/files/sync ]
then
	"${MKDIR}" -p ${webroot_directory}/${webroot_subdirectory}/sites/default/files/sync
	"${CHOWN}" -R www-data:www-data ${webroot_directory}/${webroot_subdirectory}/sites/default/files
	"${CHMOD}" -R 750 ${webroot_directory}/${webroot_subdirectory}/sites/default/files
fi

private_ip="$("${get_ip_script}")"
BUILD_MACHINE_IP="$("${extract_config_value_script}" 'BUILDMACHINEIP')"
"${SED}" -i "s/XXXXBUILD_MACHINE_IPXXXX/${BUILD_MACHINE_IP}/" ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
"${SED}" -i "s/XXXXPRIVATE_IPXXXX/${private_ip}/" ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	if [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
	then
		while [ "$(${CURL} --insecure https://localhost:443/core/install.php | ${GREP} "Drupal already installed")" = "" ]
		do
			"${SLEEP}" 5
		done

		#If this string varies in later releases or is removed then another alternative string will have  to be checked for to signify a completed install
		while [ "$(${CURL} --insecure https://localhost:443/index.php 2>/dev/null | ${GREP} "Congratulations and welcome to the Drupal community")" = "" ]
		do
			"${SLEEP}" 5
			"${DRUSH}" cache:rebuild
		done

		#The system errors out unless the cache is rebuilt so make sure that the cache has definitely been rebuilt upon completion
		#if not no then in a minute for sure
		"${SLEEP}" 23
		"${DRUSH}" cache:rebuild

		#   /bin/cp ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php  ${config_file}
	else
		website_username="$(${GREP} "WEBSITE_USERNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}' | "${AWK}" '{print $1}')"
		website_password="$(${GREP} "WEBSITE_PASSWORD:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}' | "${AWK}" '{print $1}')"

		"${DRUSH}" site-install ${database_profile}  --no-interaction
		"${DRUSH}" cache:rebuild
		"${DRUSH}" user:create ${website_username} --password="${website_password}"

		application_roles="$(${GREP} "^APPLICATION_ROLES:" ${HOME}/runtime/application.dat | ${SED} 's/APPLICATION_ROLES://g')"
		if [ "${application_roles}" = "" ]
		then
			application_roles="administrator"
		fi
		for application_role in ${application_roles}
		do
			"${DRUSH}" user:role:add "${application_role}" "${website_username}"
		done

		#   if ( [ -f ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php  ] )
		#   then
		#           /bin/cp ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php  ${config_file}
		#   fi
	fi

	#If we are looking at our webroot sourcecode we might have forgotten which database type this webroot is associated or was built against so
	#write a little note to ourselved to remind us whether we are expecting mariadb, mysql or postgres to be running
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

		if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
		then
			"${ECHO}" "For your information this application requires Postgres as its database" > /var/www/html/dbe.dat
		fi
	fi

	if ${GREP} -q '^APPLICATION_TYPE:drupal' "${HOME}/runtime/application.dat" 
	then
    	tag="DRUPAL"
	elif ${GREP} -q '^APPLICATION_TYPE:cms' "${HOME}/runtime/application.dat" 
	then
		tag="DRUPALCMS"
	fi

	theme_list="$(${GREP} "^${tag}_THEMES_TO_INSTALL:" ${HOME}/runtime/application.dat | ${SED} "s/${tag}_THEMES_TO_INSTALL://g")"

	if [ "${theme_list}" != "" ]
	then
		for theme in ${theme_list}
		do
			"${SUDO}" -u www-data /usr/local/bin/composer require "drupal/${theme}"
			"${DRUSH}" cr -y
		done
	fi

	module_list="$(${GREP} "^${tag}_MODULES_TO_INSTALL:" ${HOME}/runtime/application.dat | ${SED} "s/${tag}_MODULES_TO_INSTALL://g")"

	if [ "${module_list}" != "" ]
	then
		for module in ${module_list}
		do
			"${SUDO}" -u www-data /usr/local/bin/composer require "drupal/${module}"
			module="$(${ECHO} ${module} | ${SED} 's/:.*//g')"
			"${DRUSH}" en ${module} -y
			"${DRUSH}" cr -y
		done
	fi

	"${GREP}" "prefix" ${webroot_directory}/sites/default/settings.php | "${AWK}" -F"'" '{print $4}' > /var/www/html/dbp.dat
	"${CHOWN}" www-data:www-data /var/www/html/dbp.dat
else
	#  if ( [ -f ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php ] )
	#  then
	#          /bin/cp ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php ${config_file}
	#  fi
	APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
	if [ "$(${CAT} /var/www/html/dba.dat)" != "$(${ECHO} ${APPLICATION} | ${TR} '[:lower:]' '[:upper:]')" ]
	then
		"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
	fi
fi

#if ( [ -f ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php  ] )
#then
#        /bin/cp ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php  ${config_file}
#fi

"${ECHO}" "DRUPAL" > /var/www/html/dba.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat

"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/wr.dat

website_name="$(${GREP} "WEBSITE_NAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}' | "${SED}" 's/ //g')"

if [ "${website_name}" != "" ]
then
	"${DRUSH}" config:set system.site name "${website_name}" -y
fi

#We are in a situation now where whatever type of install we are doing, virgin, baseline or temporal our configuration file is at ${config_file}
#which is ourside of our webroot. So we want to create a symlink from inside our webroot to the actual configuration file
#if ( [ -f ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php ] )
#then
#        /bin/rm ${webroot_directory}/${webroot_subdirectory}/sites/default/settings.php
#fi

# The application descriptor lists asset directories and regular directories which are to be linked to from inside the webroot and so this bit of
# code sets up that structure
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

# Make sure that the session save path directory is set and exists as sometimes this causes an issue if its not set correctly
seesion_save_path="$(${GREP} "^CONFIG_PHP_INI:" ${HOME}/runtime/application.dat | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"

if [ ! -d ${session_save_path} ]
then
	"${MKDIR}" -p ${session_save_path}
	"${CHOWN}" www-data:www-data ${session_save_path}
	"${CHMOD}" 770 ${session_save_path}
fi

#As I said we expect all files that our outside of the webroot to be accessible and updatable by the user that the webserver is running as www-data
"${CHOWN}" -R www-data:www-data  /var/www/outside_webroot

# Had this problem https://www.drupal.org/project/sitemap/issues/3145126 if anyone knows a cleaner way I would be grateful
if [ -f ${HOME}/application/configuration/cms/drupal/htaccess.txt ]
then
	"${SED}" -i "/RewriteEngine on/ {
	r ${HOME}/application/configuration/cms/drupal/htaccess.txt
	d }" ${webroot_directory}/${webroot_subdirectory}/.htaccess
fi

if [ -f ${HOME}/application/configuration/cms/drupal/htaccess-private.txt ]
then
	"${CP}" ${HOME}/application/configuration/cms/drupal/htaccess-private.txt ${webroot_directory}/private/.htaccess
	"${CHOWN}" www-data:www-data ${webroot_directory}/private/.htaccess
	"${CHMOD}" 440 ${webroot_directory}/private/.htaccess
fi

if [ -f ${HOME}/application/configuration/cms/drupal/htaccess-tmp.txt ]
then
	"${CP}" ${HOME}/application/configuration/cms/drupal/htaccess-tmp.txt /var/www/outside_webroot/tmp/.htaccess
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/tmp/.htaccess
	"${CHMOD}" 440 /var/www/outside_webroot/tmp/.htaccess
fi

if [ ! -f ${webroot_directory}/robots.txt ]
then
	if [ -f ${HOME}/application/configuration/cms/drupal/robots.txt ]
	then
		"${CP}" ${HOME}/application/configuration/cms/drupal/robots.txt ${webroot_directory}/robots.txt
		"${CHOWN}" www-data:www-data ${webroot_directory}/robots.txt
		"${CHMOD}" 440 ${webroot_directory}/robots.txt
	fi
fi

#Because the directories outside of the webroot might be used to upload files make double sure that no malicious php files can get through to
#our directories and if the do they won't be accessible
"${FIND}" /var/www/outside_webroot -maxdepth 1 -mindepth 1 -type d -print0 | while IFS= read -r -d '' directory
do
	"${ECHO}" '<FilesMatch "\.php$">
	Require all granted
	</FilesMatch>' >> ${directory}/.htaccess
	"${CHOWN}" www-data:www-data ${directory}/.htaccess
	"${CHMOD}" 400 ${directory}/.htaccess
done

cd ${webroot_directory}

"${MV}" ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php ${config_file}
"${LN}" -s ${config_file} ${webroot_directory}/${webroot_subdirectory}/sites/default/default.settings.php
"${CHOWN}" www-data:www-data ${config_file}
"${CHMOD}" 600 ${config_file}
"${PHP}" -ln ${config_file}

if [ "$?" = "0" ]
then
	"${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET

	if [ -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
	then
		"${RM}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
	fi
else
	"${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
fi

#If anything went wrong, fire off an email
if [ ! -f  ${HOME}/runtime/INITIAL_CONFIG_SET ]
then
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy drupal configuration file to the live location during application initiation" "ERROR"
fi
