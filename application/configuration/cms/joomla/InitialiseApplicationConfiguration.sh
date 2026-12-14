#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     This script will generate a ${webroot_directory}/configuration.php using the values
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

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"

if [ ! -d ${HOME}/logs/joomla_configuration ]
then
	"${MKDIR}" -p ${HOME}/logs/joomla_configuration
fi

log_file="joomla_configuration_out"
err_file="joomla_configuration_err"

if [ ! -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/joomla_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/joomla_configuration/${err_file}"
fi

exec 1>>${HOME}/logs/joomla_configuration/${log_file}
exec 2>>${HOME}/logs/joomla_configuration/${err_file}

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
	webroot_directory="/var/www/html/joomla"
fi

#Take our own copy of the default configuration file which will still be available to work with on subsquent deployments when the
#installation folder is no longer available to work with
if [ -f ${webroot_directory}/installation/configuration.php-dist ]
then
	"${CP}" ${webroot_directory}/installation/configuration.php-dist /var/www/html/configuration.php.default
	"${CHOWN}" www-data:www-data /var/www/html/configuration.php.default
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
	config_file="/var/www/outside_webroot/configuration.php"
fi

if [ -f ${config_file} ]
then
	"${RM}" ${config_file}
fi

if [ -L ${webroot_directory}/configuration.php ]
then
	"${RM}" ${webroot_directory}/configuration.php
fi

# Make sure that the session save path directory is set and exists as sometimes this causes an issue if its not set correctly
session_save_path="$(${GREP} "^CONFIG_PHP_INI:" ${HOME}/runtime/application.dat | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"

if [ ! -d ${session_save_path} ]
then
	"${MKDIR}" -p ${session_save_path}
	"${CHOWN}" www-data:www-data ${session_save_path}
	"${CHMOD}" 770 ${session_save_path}
fi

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

#Work out what database driver we need
if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Maria)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Maria)" = "1" ]
then
	driver="mysqli"
fi

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
then
	driver="mysqli"
fi

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
then
	driver="pgsql"
fi

#Obtain the database credentials from the application descriptor because this is not an interactive installation

user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:user=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
db="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:db=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"

website_name="$(${GREP} "^WEBSITE_NAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_username="$(${GREP} "^WEBSITE_USERNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_password="$(${GREP} "^WEBSITE_PASSWORD:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
webmaster_email="$(${GREP} "^WEBMASTER_EMAIL:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_user_description="$(${GREP} "^WEBSITE_USER_DESCRIPTION:" ${HOME}/runtime/application.dat |  ${AWK} -F':' '{print $NF}')"

#This tests of the current deployment is intended to be interactive and if it is we block until the user has entered the requisite input data
#using their browser
if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	if [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
	then
		"${INOTIFYWAIT}" -e create --include '_Joomla' ${webroot_directory}/installation | while read file
		do
			"${RM}" ${webroot_directory}/installation/_Joomla*
		done

		while [ "$(HTTP_HOST=${WEBSITE_URL} ${PHP} ${webroot_directory}/cli/joomla.php core:check-updates | ${GREP} 'Your current Joomla version is')" = "" ]
		do
			"${SLEEP}" 1
		done
	else
		#Obtain the database credentials from the application descriptor because this is not an interactive installation
		"${SUDO}" -u www-data "${PHP}" ${webroot_directory}/installation/joomla.php install --site-name="${website_name}" --admin-user="${website_user_description}" --admin-email="${webmaster_email}" --admin-username="${website_username}" --admin-password="${website_password}"  --db-type="${driver}" --db-host="${HOST}:${DB_PORT}"  --db-user=${user} --db-pass=${password} --db-name=${db}  --db-prefix=${dbprefix} --db-encryption=1 --no-interaction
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

	"${GREP}" "dbprefix" ${webroot_directory}/configuration.php | "${AWK}" -F"'" '{print $2}' > /var/www/html/dbp.dat
	"${CHOWN}" www-data:www-data /var/www/html/dbp.dat
else
	#If we are here then we are not a virgin installation which means we are either a baseline type build or a temporal type build
	#This means we have to rely on the copy of the default configuration file that we preserved and kept as part of our webroot

	if [ -f /var/www/html/configuration.php.default ]
	then
		if [ -f ${webroot_directory}/configuration.php ]
		then
			"${RM}" ${webroot_directory}/configuration.php
		fi
		"${CP}" /var/www/html/configuration.php.default ${webroot_directory}/configuration.php
		"${CHOWN}" root:www-data ${webroot_directory}/configuration.php
		"${CHMOD}" 660 ${webroot_directory}/configuration.php
	fi

	#Setup the primary configuration settings in our virgin or default configuration file ready for action
	secret="$(${OPENSSL} rand -base64 32 | ${TR} -cd 'a-zA-Z0-9' | "${CUT}" -b 1-16 | "${TR}" '[:upper:]' '[:lower:]')"

	"${SED}" -i "s%\$host =.*$%\$host = '"${HOST}:${DB_PORT}"';%" ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$dbprefix =.*$%\$dbprefix = '"${dbprefix}"';%" ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$secret =.*$%\$secret = '"${secret}"';%" ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$user =.*$%\$user = '"${user}"';%" ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$password =.*$%\$password = '"${password}"';%" ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$db =.*$%\$db = '"${db}"';%" ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$dbtype =.*$%\$dbtype = '"${driver}"';%"  ${webroot_directory}/configuration.php
	"${SED}" -i "s%\$dbencryption =.*$%\$dbencryption = 1;%" ${webroot_directory}/configuration.php

	#put in here live_url which is tge WEBSITE_URL

	if [ -f ${HOME}/runtime/DBaaS_CERT ]
	then
		"${CP}" ${HOME}/runtime/DBaaS_CERT /var/www/outside_webroot/DBaaS_CERT
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
		"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
		"${SED}" -i "s%\$dbsslverifyservercert =.*$%\$dbsslverifyservercert = true;%" ${webroot_directory}/configuration.php
		"${SED}" -i "s%\$dbsslca =.*$%\$dbsslca = '/var/www/outside_webroot/DBaaS_CERT';%" ${webroot_directory}/configuration.php
	fi

	#Check that the webroot we have is actually a Joomla application and we haven't somehow got a different archive or baseline
	APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
	if [ "$(${CAT} /var/www/html/dba.dat)" != "$("${PRINTF}" '%s\n' "${APPLICATION}" | ${TR} '[:lower:]' '[:upper:]')" ]
	then
		"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
	fi
fi

#Remind ourselves at any future time that we are a Joomla application. This will be stored in the backups and the baselines and can be consulted later
"${ECHO}" "JOOMLA" > /var/www/html/dba.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat

"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/wr.dat

#These are the additional settings for our config_file. These are set in the application descriptor and so we can override any of the default
#configuration settings directly in the application descriptor meaning that we can install using a default configuration of our choosing.

for setting in $("${GREP}" "^INDIVIDUAL_SETTING:" "${HOME}/runtime/application.dat" | "${SED}" -e 's/^INDIVIDUAL_SETTING://g' -e 's/:/ /g')
do
	label="$(${ECHO} "${setting}" | ${AWK} -F'=' '{print $1}')"
	value="$(${ECHO} "${setting}" | ${AWK} -F'=' '{print $2}')"

	if [ -n "$(${GREP} "${label}" "${webroot_directory}/configuration.php")" ]
	then
		if [ "${label}" != "" ] && [ "${value}" != "" ]
		then
			"${SED}" -i "s%\$${label} =.*$%\$${label} = ${value};%" ${webroot_directory}/configuration.php
		fi
	else
		"${SED}" -i '$ i\        public $'${label}' = '${value}';' ${webroot_directory}/configuration.php
	fi
done

#We are in a situation now where whatever type of install we are doing, virgin, baseline or temporal our configuration file is at ${config_file}
#which is ourside of our webroot. So we want to create a symlink from inside our webroot to the actual configuration file
#if ( [ -f ${webroot_directory}/configuration.php ] )
#then
#        /bin/mv ${webroot_directory}/configuration.php ${config_file}
#fi

# The application descriptor lists asset directories and regular directories which are to be linked to from inside the webroot and so this bit of
# code sets up that structure
if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" != "1" ] && [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:baseline)" != "1" ]
then
	if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:0)" != "1" ]
	then
		assets_directories_to_link="$(${GREP} "^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} -e 's/^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' -e 's/:/ /g')"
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

directories="$(${GREP} "^DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} -e 's/^DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' -e 's/:/ /g')"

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

directories="$(${GREP} "^DIRECTORIES_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} -e 's/^DIRECTORIES_OUTSIDE_WEBROOT://g' -e 's/:/ /g')"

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

#We just set up .htaccess regardless of webserver type. If the webserver can use the htaccess file it will if it can't, no harm done

if [ ! -f ${webroot_directory}/.htaccess ]
then
	if [ -f ${webroot_directory}/htaccess.txt ]
	then
		"${CP}" ${webroot_directory}/htaccess.txt ${webroot_directory}/.htaccess
	fi

	if [ -f ${webroot_directory}/.htaccess ]
	then
		"${CHOWN}" www-data:www-data ${webroot_directory}/.htaccess
		"${CHMOD}" 400 ${webroot_directory}/.htaccess
	fi

	#Because the directories outside of the webroot might be used to upload files make double sure that no malicious php files can get through to
	#our directories and if the do they won't be accessible

	for directory in $("${FIND}" /var/www/outside_webroot -maxdepth 1 -mindepth 1 -type d)
	do
		"${ECHO}" '<FilesMatch "\.php$">
    Require all denied
</FilesMatch>' > ${directory}/.htaccess
		"${CHOWN}" www-data:www-data ${directory}/.htaccess
		"${CHMOD}" 400 ${directory}/.htaccess
	done
fi

if [ ! -f ${webroot_directory}/robots.txt ]
then
	if [ -f ${HOME}/application/configuration/cms/joomla/robots.txt ]
	then
		"${CP}" ${HOME}/application/configuration/cms/joomla/robots.txt ${webroot_directory}/robots.txt
		"${CHOWN}" www-data:www-data ${webroot_directory}/robots.txt
		"${CHMOD}" 440 ${webroot_directory}/robots.txt
	fi
fi

#Install any extensions that we are configured to install. As far as I can see these will need to be enabled explicitly with the joomla backend
#before they are available for use

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	"${CHOWN}" -R www-data:www-data ${webroot_directory}
	
	for extension_url in $("${GREP}" "^EXTENSION_URL:" "${HOME}/runtime/application.dat" | "${SED}" 's/^EXTENSION_URL://g')
	do
		"${SUDO}" -u www-data "${PHP}" ${webroot_directory}/cli/joomla.php extension:install --url=${extension_url}
	done
fi

#/bin/echo "<?php require( '${config_file}' ); ?>" > ${webroot_directory}/configuration.php

"${MV}" ${webroot_directory}/configuration.php ${config_file}
"${LN}" -s ${config_file} ${webroot_directory}/configuration.php
"${CHOWN}" www-data:www-data ${config_file}
"${CHMOD}" 600 ${config_file}

if "${PHP}" -ln "${config_file}"
then
    "${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET"
    "${RM}" -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
else
    "${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
fi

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
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy joomla configuration file to the live location during application initiation" "ERROR"
fi
