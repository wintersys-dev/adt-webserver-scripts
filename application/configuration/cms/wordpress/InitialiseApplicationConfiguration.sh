#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     This script will generate a ${webroot_directory}/wp-config.php using the values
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
send_email_script="${HOME}/services/email/SendEmail.sh"

set -x

if [ ! -d ${HOME}/logs/wordpress_configuration ]
then
	"${MKDIR}" -p ${HOME}/logs/wordpress_configuration
fi

log_file="wordpress_configuration_out"
err_file="wordpress_configuration_err"

if [ ! -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/wordpress_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/wordpress_configuration/${err_file}"
fi

exec 1>>${HOME}/logs/wordpress_configuration/${log_file}
exec 2>>${HOME}/logs/wordpress_configuration/${err_file}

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
	webroot_directory="/var/www/html/wordpress"
fi

#Take our own copy of the default configuration file which will still be available to work with on subsquent deployments when the
#installation folder is no longer available to work with
if [ -f ${webroot_directory}/wp-config-sample.php ]
then
	"${CP}" ${webroot_directory}/wp-config-sample.php /var/www/html/wp-config.php.default
	"${CHOWN}" www-data:www-data /var/www/html/wp-config.php.default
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
	config_file="/var/www/outside_webroot/wp-config.php"
fi

if [ -f ${config_file} ]
then
	"${RM}" ${config_file}
fi

if [ -L ${webroot_directory}/wp-config.php ]
then
	"${RM}" ${webroot_directory}/wp-config.php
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

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
website_name="$(${GREP} "^WEBSITE_NAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_username="$(${GREP} "^WEBSITE_USERNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_password="$(${GREP} "^WEBSITE_PASSWORD:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
webmaster_email="$(${GREP} "^WEBMASTER_EMAIL:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_user_description="$(${GREP} "^WEBSITE_USER_DESCRIPTION:" ${HOME}/runtime/application.dat |  ${AWK} -F':' '{print $NF}')"
db_user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:DB_USER=" ${HOME}/runtime/application.dat |  ${AWK} -F'=' '{print $NF}')"
db_password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:DB_PASSWORD=" ${HOME}/runtime/application.dat |  ${AWK} -F'=' '{print $NF}')"
db_name="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:DB_NAME=" ${HOME}/runtime/application.dat |  ${AWK} -F'=' '{print $NF}')"

#This tests of the current deployment is intended to be interactive and if it is we block until the user has entered the requisite input data
#using their browser
if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	if [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
	then
		"${SUDO}" -u www-data /usr/local/bin/wp config create --dbuser="${db_user}" --dbpass="${db_password}" --dbname="${db_name}" --dbhost="${HOST}:${DB_PORT}" --dbprefix="${dbprefix}" --config-file="${webroot_directory}/wp-config.php" --skip-check --path="${webroot_directory}"
		"${SUDO}" -u www-data /usr/local/bin/wp config set "MYSQL_CLIENT_FLAGS" "MYSQLI_CLIENT_SSL" --raw --config-file="${webroot_directory}/wp-config.php"

		if [ -f ${webroot_directory}/wp-config.php ]
		then
			ready="0"
			while [ "${ready}" = "0" ]
			do
				if [ "$(${SUDO} -u www-data /usr/local/bin/wp db check --path="${webroot_directory}" | ${GREP} "Success")" != "" ]
				then
					ready="1"
				fi
				"${SLEEP}" 1
			done
		fi
	else
		"${SUDO}" -u www-data /usr/local/bin/wp config create --dbuser="${db_user}" --dbpass="${db_password}" --dbname="${db_name}" --dbhost="${HOST}:${DB_PORT}" --dbprefix="${dbprefix}" --config-file="${webroot_directory}/wp-config.php" --skip-check --path="${webroot_directory}"
		"${SUDO}" -u www-data /usr/local/bin/wp config set "MYSQL_CLIENT_FLAGS" "MYSQLI_CLIENT_SSL" --raw --config-file="${webroot_directory}/wp-config.php"

		if [ "$(${SUDO} -u www-data /usr/local/bin/wp db check  --path="${webroot_directory}" | ${GREP} 'Success:')" != "" ]
		then
			"${SUDO}" -u www-data /usr/local/bin/wp core install --url="${WEBSITE_URL}" --title="${website_name}" --admin_user="${website_username}" --admin_password="${website_password}" --admin_email="${webmaster_email}" --path="${webroot_directory}"
			plugins_to_install="$(${GREP} "^PLUGINS_TO_INSTALL:" ${HOME}/runtime/application.dat | ${SED} 's/PLUGINS_TO_INSTALL//g' | "${SED}" 's/:/ /g')"

			for plugin in ${plugins_to_install}
			do
				"${SUDO}" -u www-data /usr/local/bin/wp plugin install ${plugin} --path="${webroot_directory}"
			done

			#The special plugin to hide the admin login area with the value set in the application configuration file
			hidden_admin_login="$(${GREP} "^HIDDEN_ADMIN_LOGIN:" ${HOME}/runtime/application.dat | ${SED} 's/HIDDEN_ADMIN_LOGIN//g' | "${SED}" 's/:/ /g')"

			"${SUDO}" -u www-data /usr/local/bin/wp plugin install wps-hide-login --path="${webroot_directory}" --activate
			"${SUDO}" -u www-data /usr/local/bin/wp option update whl_page "${hidden_admin_login}" --path="${webroot_directory}"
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
		fi

		"${GREP}" "table_prefix" ${webroot_directory}/wp-config.php | "${AWK}" -F"\'" '{print $2}'  > /var/www/html/dbp.dat
		"${CHOWN}" www-data:www-data /var/www/html/dbp.dat
	fi
else
	APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
	if [ "$(${CAT} /var/www/html/dba.dat)" != "$(${ECHO} ${APPLICATION} | ${TR} '[:lower:]' '[:upper:]')" ]
	then
		"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
		exit
	fi
	"${SUDO}" -u www-data /usr/local/bin/wp config create --dbuser="${db_user}" --dbpass="${db_password}" --dbname="${db_name}" --dbhost="${HOST}:${DB_PORT}" --dbprefix="${dbprefix}" --config-file="${config_file}" --skip-check --path="${webroot_directory}"
	"${SUDO}" -u www-data /usr/local/bin/wp config set "MYSQL_CLIENT_FLAGS" "MYSQLI_CLIENT_SSL" --raw --config-file="${webroot_directory}/wp-config.php"

	if [ "$(${SUDO} -u www-data /usr/local/bin/wp core is-installed --path="${webroot_directory}" 2>&1 | ${GREP} 'Error')" != "" ]
	then
		"${send_email_script}" "DB Check failed" "Could not verify database during wordpress installation" "ERROR"
	fi
fi

#Remind ourselves at any future time that we are a wordpress application. This will be stored in the backups and the baselines and can be consulted later
"${ECHO}" "WORDPRESS" > /var/www/html/dba.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat

"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/wr.dat

#We are in a situation now where whatever type of install we are doing, virgin, baseline or temporal our configuration file is at ${config_file}
#which is ourside of our webroot. So we want to create a symlink from inside our webroot to the actual configuration file
#if ( [ -f ${webroot_directory}/wp-config.php ] )
#then
#        /bin/mv ${webroot_directory}/wp-config.php ${config_file}
#fi

for setting in $("${GREP}" "^INDIVIDUAL_SETTING:" ${HOME}/runtime/application.dat | "${SED}" 's/^INDIVIDUAL_SETTING://g' | "${AWK}" -F'::' '{print $NF}' | "${SED}" 's/^://g')
do
	label="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $1}')"
	value="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $NF}')"
	if [ "${label}" != "" ] && [ "${value}" != "" ]
	then
		"${SUDO}" -u www-data wp config set "${label}" "${value}" --config-file="${webroot_directory}/wp-config.php"
	fi
done

for setting in $("${GREP}" "^INDIVIDUAL_SETTING_UNQUOTED:" ${HOME}/runtime/application.dat | "${SED}" 's/^INDIVIDUAL_SETTING://g' | "${AWK}" -F'::' '{print $NF}' | "${SED}" 's/^://g')
do
	label="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $1}')"
	value="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $NF}')"
	if [ "${label}" != "" ] && [ "${value}" != "" ]
	then
		"${SUDO}" -u www-data wp config set "${label}" "${value}" --raw --config-file="${webroot_directory}/wp-config.php"
	fi
done

if [ -f ${HOME}/runtime/DBaaS_CERT ]
then
	"${CP}" ${HOME}/runtime/DBaaS_CERT /var/www/outside_webroot/DBaaS_CERT
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
	"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	"${SUDO}" -u www-data wp config set "MYSQL_SSL_CA" "/var/www/outside_webroot/DBaaS_CERT" --config-file="${webroot_directory}/wp-config.php"
fi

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

if [ ! -f ${webroot_directory}/.htaccess ]
then
	if [ -f ${HOME}/application/configuration/cms/wordpress/htaccess.txt ]
	then
		"${CP}" ${HOME}/application/configuration/cms/wordpress/htaccess.txt ${webroot_directory}/.htaccess
	fi

	if [ -f ${webroot_directory}/.htaccess ]
	then
		"${CHOWN}" www-data:www-data ${webroot_directory}/.htaccess
		"${CHMOD}" 400 ${webroot_directory}/.htaccess
	fi

	#Because the directories outside of the webroot might be used to upload files make double sure that no malicious php files can get through to
	#our directories and if the do they won't be accessible

	for directory in `"${FIND}" /var/www/outside_webroot -maxdepth 1 -mindepth 1 -type d`
	do
		"${ECHO}" '<FilesMatch "\.php$">
		Require all granted
		</FilesMatch>' > ${directory}/.htaccess
		"${CHOWN}" www-data:www-data ${directory}/.htaccess
		"${CHMOD}" 440 ${directory}/.htaccess
	done
fi

if [ ! -f ${webroot_directory}/robots.txt ]
then
	if [ -f ${HOME}/application/configuration/cms/wordpress/robots.txt ]
	then
		"${CP}" ${HOME}/application/configuration/cms/wordpress/robots.txt ${webroot_directory}/robots.txt
		"${CHOWN}" www-data:www-data ${webroot_directory}/robots.txt
		"${CHMOD}" 440 ${webroot_directory}/robots.txt
	fi
fi

"${MV}" ${webroot_directory}/wp-config.php /var/www/html/wp-config.php
#/usr/bin/ln -s ${config_file} ${webroot_directory}/wp-config.php
"${CHMOD}" 600 /var/www/html/wp-config.php
"${CHOWN}" www-data:www-data /var/www/html/wp-config.php
"${PHP}" -ln /var/www/html/wp-config.php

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
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy wordpres configuration file to the live location during application initiation" "ERROR"
fi
