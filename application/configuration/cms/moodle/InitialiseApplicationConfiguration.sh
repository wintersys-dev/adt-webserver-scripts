#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     This script will generate a /var/www/html/config.php using the values that you have set in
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

if [ ! -d ${HOME}/logs/moodle_configuration ]
then
	"${MKDIR}" -p ${HOME}/logs/moodle_configuration
fi

log_file="moodle_configuration_out"
err_file="moodle_configuration_err"

if [ ! -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/moodle_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/moodle_configuration/${err_file}"
fi

exec 1>>${HOME}/logs/moodle_configuration/${log_file}
exec 2>>${HOME}/logs/moodle_configuration/${err_file}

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
	webroot_directory="/var/www/html/moodle"
fi

if [ -f ${webroot_directory}/config-dist.php ]
then
	"${CP}" ${webroot_directory}/config-dist.php /var/www/html/config.php.default
	"${CHOWN}" www-data:www-data /var/www/html/config.php.default
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

config_file="$(${GREP} "^CONFIG_FILE:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${config_file}" = "" ]
then
	config_file="/var/www/html/config.php"
fi

if [ -f ${config_file} ]
then
	"${RM}" ${config_file}
fi

if [ -L ${webroot_directory}/config.php ]
then
	"${RM}" ${webroot_directory}/config.php
fi

# Make sure that the session save path directory is set and exists as sometimes this causes an issue if its not set correctly
session_save_path="$(${GREP} "^CONFIG_PHP_INI:" ${HOME}/runtime/application.dat | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"

if [ ! -d ${session_save_path} ]
then
	"${MKDIR}" -p ${session_save_path}
	"${CHOWN}" www-data:www-data ${session_save_path}
	"${CHMOD}" 770 ${session_save_path}
fi

if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix="adt$(${TR} -dc a-z </dev/urandom | ${HEAD} -c 5; ${ECHO})_"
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

no_tls=""
if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Maria)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Maria)" = "1" ]
then
	dbtype="mariadb"
	no_tls="_notls"
fi

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
then
	dbtype="mysqli"
	no_tls="_notls"
fi

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
then
	dbtype="pgsql"
fi

user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:user=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
db="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:db=" ${HOME}/runtime/application.dat | ${AWK} -F'=' '{print $NF}' | "${SED}" "s%'%%g")"
website_username="$(${GREP} "^WEBSITE_USERNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_password="$(${GREP} "^WEBSITE_PASSWORD:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_fullname="$(${GREP} "^WEBSITE_FULLNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
website_shortname="$(${GREP} "^WEBSITE_SHORTNAME:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
webmaster_email="$(${GREP} "^WEBMASTER_EMAIL:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
dbuser="$(${GREP} '^MANDATORY_INDIVIDUAL_SETTING:dbuser=' ${HOME}/runtime/application.dat | "${AWK}" -F'=' '{print $NF}')"
dbpass="$(${GREP} '^MANDATORY_INDIVIDUAL_SETTING:dbpass=' ${HOME}/runtime/application.dat | "${AWK}" -F'=' '{print $NF}')"
dbname="$(${GREP} '^MANDATORY_INDIVIDUAL_SETTING:dbname=' ${HOME}/runtime/application.dat | "${AWK}" -F'=' '{print $NF}')"

if [ -f ${webroot_directory}/config.php ]
then
	"${RM}" ${webroot_directory}/config.php
fi

if [ -f /var/www/outside_webroot/config.php ]
then
	"${RM}" /var/www/outside_webroot/config.php
fi

if [ ! -d ${webroot_config}/moodledata ]
then
	"${MKDIR}" -p ${webroot_config}/moodledata
	"${CHOWN}" -R www-data:www-data ${webroot_config}/moodledata
	"${CHMOD}" 755 ${webroot_config}/moodledata
fi

cd ${webroot_directory}

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	if [ "$(${GREP} "^INTERACTIVE_APPLICATION_INSTALL" ${HOME}/runtime/application.dat | ${SED} 's/INTERACTIVE_APPLICATION_INSTALL://g' | "${SED}" 's/:/ /g')" = "yes" ]
	then
		WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
		"${SUDO}" -u www-data "${PHP}" /var/www/html/moodle/admin/cli/install.php --skip-database --agree-license --non-interactive --adminuser="${website_username}" --adminpass="${website_password}" --adminemail="${webmaster_email}" --dbport="${DB_PORT}" --dbhost="${HOST}" --dbuser="${dbuser}${no_tls}" --dbpass="${dbpass}" --dbname="${dbname}" --dbtype="${dbtype}" --prefix="${dbprefix}" --wwwroot="https://${WEBSITE_URL}" --dataroot="${webroot_directory}/moodledata" --fullname="${website_fullname}" --shortname="${website_shortname}" --chmod=2770

		if [ -f ${webroot_directory}/config.php ]
		then
			"${SED}" -i 's/_notls//g' ${webroot_directory}/config.php
			"${SED}" -i '/require_once/d' ${webroot_directory}/config.php
			"${SED}" -i "/\$CFG->dboptions/a     'ssl' => 'require'," ${webroot_directory}/config.php
			"${ECHO}" "\$CFG->tempdir   = '/var/www/outside_webroot/tmp';" >> ${webroot_directory}/config.php
			"${ECHO}" '$CFG->routerconfigured = true;' >> ${webroot_directory}/config.php
			"${ECHO}" '$CFG->preventexecpath = true;' >> ${webroot_directory}/config.php
			"${ECHO}" "require_once('"${webroot_directory}"/public/lib/setup.php');" >> ${webroot_directory}/config.php
		fi

		apt install lynx -qq -y

		while [ "$(${YES} | ${LYNX} --dump -accept_all_cookies https://${WEBSITE_URL} | ${GREP} "Your learning journey starts here. Access courses, connect with peers")" = "" ]
		do
			"${SLEEP}" 1
		done

	else
		WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"

		"${SUDO}" -u www-data "${PHP}" /var/www/html/moodle/admin/cli/install.php --skip-database --agree-license --non-interactive --adminuser="${website_username}" --adminpass="${website_password}" --adminemail="${webmaster_email}" --dbport="${DB_PORT}" --dbhost="${HOST}" --dbuser="${dbuser}${no_tls}" --dbpass="${dbpass}" --dbname="${dbname}" --dbtype="${dbtype}" --prefix="${dbprefix}" --wwwroot="https://${WEBSITE_URL}" --dataroot="${webroot_directory}/moodledata" --fullname="${website_fullname}" --shortname="${website_shortname}" --chmod=2770

		if [ -f ${webroot_directory}/config.php ]
		then
			"${SED}" -i 's/_notls//g' ${webroot_directory}/config.php
			"${SED}" -i '/require_once/d' ${webroot_directory}/config.php
			"${SED}" -i "/\$CFG->dboptions/a     'ssl' => 'require'," ${webroot_directory}/config.php
			"${ECHO}" "\$CFG->tempdir   = '/var/www/outside_webroot/tmp';" >> ${webroot_directory}/config.php
			"${ECHO}" '$CFG->routerconfigured = true;' >> ${webroot_directory}/config.php
			"${ECHO}" '$CFG->preventexecpath = true;' >> ${webroot_directory}/config.php
			"${ECHO}" "require_once('"${webroot_directory}"/public/lib/setup.php');" >> ${webroot_directory}/config.php
		fi

		"${SUDO}" -u www-data "${PHP}" /var/www/html/moodle/admin/cli/install_database.php --agree-license --adminuser="${website_username}" --adminpass="${website_password}" --adminemail="${webmaster_email}" --fullname="${website_fullname}" --shortname="${website_shortname}"
	fi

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

		if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
		then
			"${ECHO}" "For your information this application requires Postgres as its database" > /var/www/html/dbe.dat
		fi
	fi

	"${GREP}" "\$CFG->prefix" ${webroot_directory}/config.php | "${AWK}" -F"'" '{print $2}' > /var/www/html/dbp.dat
	"${CHOWN}" www-data:www-data /var/www/html/dbp.dat
else

	if [ -f /var/www/html/config.php.default ]
	then
		if [ -f ${webroot_directory}/config.php ]
		then
			"${RM}" ${webroot_directory}/config.php
		fi
		"${CP}" /var/www/html/config.php.default ${webroot_directory}/config.php
		"${CHOWN}" root:www-data ${webroot_directory}/config.php
		"${CHMOD}" 660 ${webroot_directory}/config.php
	fi

	WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"

	"${CHOWN}" www-data:www-data ${webroot_directory}
	"${CHOWN}" -R www-data:www-data ${webroot_directory}/moodledata

	"${SUDO}" -u www-data "${PHP}" /var/www/html/moodle/admin/cli/install.php --skip-database --agree-license --non-interactive --adminuser="${website_username}" --adminpass="${website_password}" --adminemail="${webmaster_email}" --dbport="${DB_PORT}" --dbhost="${HOST}" --dbuser="${dbuser}${no_tls}" --dbpass="${dbpass}" --dbname="${dbname}" --dbtype="${dbtype}" --prefix="${dbprefix}" --wwwroot="https://${WEBSITE_URL}" --dataroot="${webroot_directory}/moodledata" --fullname="${website_fullname}" --shortname="${website_shortname}" --chmod=2770

	"${SED}" -i 's/_notls//g' ${webroot_directory}/config.php
	"${SED}" -i '/require_once/d' ${webroot_directory}/config.php
	"${ECHO}" "\$CFG->tempdir   = '/var/www/outside_webroot/tmp';" >> ${webroot_directory}/config.php
	"${ECHO}" '$CFG->routerconfigured = true;' >> ${webroot_directory}/config.php
	"${ECHO}" '$CFG->preventexecpath = true;' >> ${webroot_directory}/config.php

	if [ -f ${HOME}/runtime/DBaaS_CERT ]
	then
		"${CP}" ${HOME}/runtime/DBaaS_CERT /var/www/outside_webroot/DBaaS_CERT
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
		"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
		"${ECHO}" "\$CFG->dboptions = array (
		'dbcollation'       => 'utf8mb4_unicode_ci',
		'dbport'            => '"${DB_PORT}"',
		'ssl'               => 'require',
		'sslca'             => '/var/www/outside_webroot/DBaaS_CERT',
		'sslverify'         => true
		);" > ${HOME}/runtime/dbaas_settings.dat

		"${PERL}" -i -p0e 's/\$CFG->dboptions.*\);/XXXXDB_OPTIONSXXXX/s' ${webroot_directory}/config.php
		"${SED}" -i -e "/XXXXDB_OPTIONSXXXX/{r ${HOME}/runtime/dbaas_settings.dat" -e 'd}' ${webroot_directory}/config.php
		"${RM}" ${HOME}/runtime/dbaas_settings.dat
	else
		"${SED}" -i "/\$CFG->dboptions/a     'ssl' => 'require'," ${webroot_directory}/config.php
	fi

	"${ECHO}" "require_once('"${webroot_directory}"/public/lib/setup.php');" >> ${webroot_directory}/config.php

	APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
	if [ "$(${CAT} /var/www/html/dba.dat)" != "$(${ECHO} ${APPLICATION} | ${TR} '[:lower:]' '[:upper:]')" ]
	then
		"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
	fi
fi

#This is how we tell ourselves this is a moodle application
"${ECHO}" "MOODLE" > /var/www/html/dba.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat

"${SED}" -i '/.*require_once.*/d' ${webroot_directory}/config.php
bin/echo '$CFG->routerconfigured = true;' >> ${webroot_directory}/config.php
"${ECHO}" '$CFG->preventexecpath = true;' >> ${webroot_directory}/config.php
"${ECHO}" "require_once('"${webroot_directory}"/public/lib/setup.php');" >> ${webroot_directory}/config.php

#Install any extensions that we are configured to install. As far as I can see these will need to be enabled explicitly with the joomla backend
#before they are available for use
if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	if [ ! -d ${HOME}/runtime/moodle_workingdir ]
	then
		"${MKDIR}" -p ${HOME}/runtime/moodle_workingdir
	else
		"${RM}" -r ${HOME}/runtime/moodle_workingdir/*
	fi

	"${CHOWN}" -R www-data:www-data ${webroot_directory}
	for install_details in $("${GREP}" "^ACTIVITY_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^ACTIVITY_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"

		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/mod/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/mod
	done

	for install_details in $("${GREP}" "^BLOCKS_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^BLOCKS_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/blocks/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/blocks
	done

	for install_details in $("${GREP}" "^THEMES_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^THEMES_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/theme/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/theme
	done

	for install_details in $("${GREP}" "^ENROL_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^ENROL_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/enrol/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/enrol
	done

	for install_details in $("${GREP}" "^FILTER_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^FILTER_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/filter/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/filter
	done

	for install_details in $("${GREP}" "^AUTH_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^AUTH_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/auth/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/auth
	done

	for install_details in $("${GREP}" "^LOCAL_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^LOCAL_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/local/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/local
	done

	for install_details in $("${GREP}" "^QUESTION_EXTENSION_URL:" ${HOME}/runtime/application.dat | "${SED}" -e 's/^QUESTION_EXTENSION_URL://g')
	do
		extension_url="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $1}')"
		directory_name="$(${ECHO} ${install_details} | ${AWK} -F'|' '{print $2}')"
		cd ${HOME}/runtime/moodle_workingdir
		"${WGET}" ${extension_url}
		"${UNZIP}"  *.zip
		"${RM}" *.zip
		"${MV}" * ${webroot_directory}/public/question/${directory_name}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/public/question
	done

	"${RM}" -r ${HOME}/runtime/moodle_workingdir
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

if [ -f ${HOME}/application/configuration/cms/moodle/htaccess.txt ]
then
	"${CP}" ${HOME}/application/configuration/cms/moodle/htaccess.txt /var/www/html/moodle/.htaccess
	"${CHOWN}" root:www-data /var/www/html/moodle/.htaccess
fi

if [ ! -f ${webroot_directory}/robots.txt ]
then
	if [ -f ${HOME}/application/configuration/cms/moodle/robots.txt ]
	then
		"${CP}" ${HOME}/application/configuration/cms/moodle/robots.txt ${webroot_directory}/robots.txt
		"${CHOWN}" www-data:www-data ${webroot_directory}/robots.txt
		"${CHMOD}" 440 ${webroot_directory}/robots.txt
	fi
fi

"${MV}" ${webroot_directory}/config.php ${config_file}
"${LN}" -s ${config_file} ${webroot_directory}/config.php
"${CHOWN}" www-data:www-data ${webroot_directory}/config.php
"${CHMOD}" 660 ${webroot_directory}/config.php
"${PHP}" -ln ${config_file}

if [ "$?" = "0" ]
then
	"${SUDO}" -u www-data "${PHP}" ${webroot_directory}/admin/cli/upgrade.php  --non-interactive
	if [ "$?" = "0" ]
	then
		"${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET
		if [ -f ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED ]
		then
			"${RM}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
		fi
	fi
else
	"${TOUCH}" ${HOME}/runtime/INITIAL_CONFIG_SET_FAILED
fi

if [ ! -f  ${HOME}/runtime/INITIAL_CONFIG_SET ]
then
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy moodle configuration file to the live location during application initiation" "ERROR"
fi
