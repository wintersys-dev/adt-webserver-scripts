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

if [ ! -d ${HOME}/logs/social-messenger_configuration ]
then
	"${MKDIR}" -p ${HOME}/logs/social-messenger_configuration
fi

log_file="social-messenger_configuration_out"
err_file="social-messenger_configuration_err"

if [ -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/social-messenger_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/social-messenger_configuration/${err_file}"
fi

exec 1>>${HOME}/logs/social-messenger_configuration/${log_file}
exec 2>>${HOME}/logs/social-messenger_configuration/${err_file}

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
	webroot_directory="/var/www/html/social-messenger"
fi

if [ -f ${webroot_directory}/config.php ]
then
	"${CP}" ${webroot_directory}/config.php /var/www/html/config.php.default
	"${CHOWN}" www-data:www-data /var/www/html/config.php.default
fi

config_file="$(${GREP} "^CONFIG_FILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file}" = "" ]
then
	config_file="/var/www/html/config.php"
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

#if ( [ -f ${webroot_directory}/config.php ] )
#then
#        /bin/rm ${webroot_directory}/config.php
#fi

#if ( [ ! -f ${webroot_directory}/config.php ] || [ "$(/usr/bin/diff /var/www/html/config.php.default ${webroot_directory}/config.php)" != "" ] )
#then
#        /bin/cp /var/www/html/config.php.default ${webroot_directory}/config.php
#fi

# Make sure that the session save path directory is set and exists as sometimes this causes an issue if its not set correctly
session_save_path="$(${GREP} "^CONFIG_PHP_INI:" ${HOME}/runtime/application.dat | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"

if [ ! -d ${session_save_path} ]
then
	"${MKDIR}" -p ${session_save_path}
	"${CHOWN}" www-data:www-data ${session_save_path}
	"${CHMOD}" 770 ${session_save_path}
fi

if [ -f ${config_file} ]
then
	"${RM}" ${config_file}
fi

if [ -L ${webroot_directory}/config.php ]
then
	"${RM}" ${webroot_directory}/config.php
fi

dbprefix="social_messenger_" #This is expected to be present even though it is not used by other parts of the processing
"${ECHO}" "${dbprefix}" > /var/www/html/dbp.dat
"${CHOWN}" www-data:www-data /var/www/html/dbp.dat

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
	if [ -f ${HOME}/runtime/DBaaS_CERT ]
	then
		"${CP}" ${HOME}/runtime/DBaaS_CERT /var/www/outside_webroot/DBaaS_CERT
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
		"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	fi
	#/bin/sed -i "s;XXXXHOMEXXXX;${HOME};" ${webroot_directory}/config.php
fi

user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:user=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")${tls_suffix}"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
dbname="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:db=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"

#/bin/cp ${webroot_directory}/config.php ${config_file}
#/bin/chown www-data:www-data ${config_file}
#/bin/chmod 400 ${config_file}

if [ -f /var/www/html/config.php.default ]
then
	if [ -f ${webroot_directory}/config.php ]
	then
		"${RM}" ${webroot_directory}/config.php
	fi
	"${CP}" /var/www/html/config.php.default ${webroot_directory}/config.php
	"${CHOWN}" root:www-data ${webroot_directory}/config.php
	"${CHMOD}" 640 ${webroot_directory}/config.php
fi

"${SED}"  -i 's/define("DB_SERVER", "localhost");/define("DB_SERVER", "'${HOST}:${DB_PORT}'");/g' ${webroot_directory}/config.php
"${SED}"  -i 's/define("DB_USERNAME", "root");/define("DB_USERNAME", "'${user}'");/g' ${webroot_directory}/config.php
"${SED}"  -i 's/define("DB_PASSWORD", "");/define("DB_PASSWORD", "'${password}'");/g' ${webroot_directory}/config.php
"${SED}"  -i 's/define("DB_NAME", "social_messenger_db");/define("DB_NAME", "'${dbname}'");/g' ${webroot_directory}/config.php

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	"${SED}" -i "s/social_messenger_db/${dbname}/g" ${webroot_directory}/database.sql
	"${connect_to_remote_my_sql_script}" < ${webroot_directory}/database.sql
else
	"${TOUCH}" ${webroot_directory}/installation/INSTALLED
	"${CHOWN}" www-data:www-data ${webroot_directory}/installation/INSTALLED
fi

#This is how we tell ourselves this is a the Open Source Social Network  application
"${ECHO}" "SOCIAL-MESSENGER" > /var/www/html/dba.dat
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

"${MV}" ${webroot_directory}/config.php ${config_file}
"${LN}" -s ${config_file} ${webroot_directory}/config.php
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

if [ ! -f  ${HOME}/runtime/INITIAL_CONFIG_SET ]
then
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy ossn configuration file to the live location during application initiation" "ERROR"
fi
