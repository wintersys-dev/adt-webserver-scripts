#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     Configure Moodle config.php & outside-webroot links from a backup deployment
#: Author:      Peter Winter
#: Date:        24/12/2026
#: Version:     2.0
#:
#: Usage:       InitialiseApplicationConfiguration.sh [-h|--help]
###################################################################################
set -e
if [ -r /home/homedir.dat ]
then
	HOME="$(cat /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

	if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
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

[ -d "${HOME}/logs/moodle_configuration" ] || "${MKDIR}" -p "${HOME}/logs/moodle_configuration"

log_file="moodle_configuration_out"
err_file="moodle_configuration_err"

if [ ! -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/moodle_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/moodle_configuration/${err_file}"
fi

exec 1>>"${HOME}/logs/moodle_configuration/${log_file}"
exec 2>>"${HOME}/logs/moodle_configuration/${err_file}"

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"

archived_webroot_directory=""
[ -f /var/www/html/wr.dat ] && archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ -n "${archived_webroot_directory}" ]
then
	webroot_directory="${archived_webroot_directory}"
fi
[ -n "${webroot_directory}" ] || webroot_directory="/var/www/html/moodle"

APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
if [ -f /var/www/html/dba.dat ] && [ "$(${CAT} /var/www/html/dba.dat)" != "$(${ECHO} "${APPLICATION}" | ${TR} '[:lower:]' '[:upper:]')" ]
then
	"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
	exit 1
fi

if [ -f "${webroot_directory}/config-dist.php" ]
then
	"${CP}" "${webroot_directory}/config-dist.php" /var/www/html/config.php.default
	"${CHOWN}" www-data:www-data /var/www/html/config.php.default
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" -p /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

config_file="$(${GREP} "^CONFIG_FILE:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
[ -n "${config_file}" ] || config_file="/var/www/outside_webroot/config.php"

[ -f "${config_file}" ] && "${RM}" -f "${config_file}"
[ -L "${webroot_directory}/config.php" ] && "${RM}" -f "${webroot_directory}/config.php"
[ -f "${webroot_directory}/config.php" ] && "${RM}" -f "${webroot_directory}/config.php"

session_save_path="$(${GREP} "^CONFIG_PHP_INI:" "${HOME}/runtime/application.dat" | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"
if [ -n "${session_save_path}" ] && [ ! -d "${session_save_path}" ]
then
	"${MKDIR}" -p "${session_save_path}"
	"${CHOWN}" www-data:www-data "${session_save_path}"
	"${CHMOD}" 770 "${session_save_path}"
fi

if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix="mdl_"
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
fi
DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

dbtype="mariadb"
if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || \
   [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
then
	dbtype="mysqli"
elif [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || \
     [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
then
	dbtype="pgsql"
fi

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
dbuser="$(${GREP} '^MANDATORY_INDIVIDUAL_SETTING:dbuser=' "${HOME}/runtime/application.dat" | "${AWK}" -F'=' '{print $NF}')"
dbpass="$(${GREP} '^MANDATORY_INDIVIDUAL_SETTING:dbpass=' "${HOME}/runtime/application.dat" | "${AWK}" -F'=' '{print $NF}')"
dbname="$(${GREP} '^MANDATORY_INDIVIDUAL_SETTING:dbname=' "${HOME}/runtime/application.dat" | "${AWK}" -F'=' '{print $NF}')"

dataroot="/var/moodledata"
if [ ! -d "${dataroot}" ]
then
	"${MKDIR}" -p "${dataroot}"
fi
"${CHOWN}" -R www-data:www-data "${webroot_directory}" "${dataroot}"
"${CHMOD}" 750 "${dataroot}"

ssl_options=""
if [ -f "${HOME}/runtime/DBaaS_CERT" ]
then
	"${CP}" "${HOME}/runtime/DBaaS_CERT" /var/www/outside_webroot/DBaaS_CERT
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
	"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	ssl_options="  'ssl' => 'require',
  'sslca' => '/var/www/outside_webroot/DBaaS_CERT',
  'sslverify' => true,"
fi

setup_php="${webroot_directory}/lib/setup.php"
[ -f "${webroot_directory}/public/lib/setup.php" ] && setup_php="${webroot_directory}/public/lib/setup.php"

"${CAT}" > "${config_file}" <<EOF
<?php
unset(\$CFG);
global \$CFG;
\$CFG = new stdClass();

\$CFG->dbtype    = '${dbtype}';
\$CFG->dblibrary = 'native';
\$CFG->dbhost    = '${HOST}';
\$CFG->dbname    = '${dbname}';
\$CFG->dbuser    = '${dbuser}';
\$CFG->dbpass    = '${dbpass}';
\$CFG->prefix    = '${dbprefix}';
\$CFG->dboptions = array (
  'dbpersist' => 0,
  'dbport' => '${DB_PORT}',
  'dbsocket' => '',
  'dbcollation' => 'utf8mb4_unicode_ci',
${ssl_options}
);

\$CFG->wwwroot   = 'https://${WEBSITE_URL}';
\$CFG->dataroot  = '${dataroot}';
\$CFG->tempdir   = '/var/www/outside_webroot/tmp';
\$CFG->admin     = 'admin';
\$CFG->directorypermissions = 02770;
\$CFG->routerconfigured = true;
\$CFG->preventexecpath = true;

require_once('${setup_php}');
EOF
"${LN}" -s "${config_file}" "${webroot_directory}/config.php"
"${CHOWN}" www-data:www-data "${config_file}"
"${CHMOD}" 440 "${config_file}"

"${ECHO}" "MOODLE" > /var/www/html/dba.dat
"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat /var/www/html/wr.dat

# Link outside-webroot asset directories for temporal backups
if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:baseline)" != "1" ]
then
	if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:0)" != "1" ]
	then
		assets_directories_to_link="$(${GREP} "^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} -e 's/^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' -e 's/:/ /g')"
		for asset_directory in ${assets_directories_to_link}
		do
			link_directory="${webroot_directory}/${asset_directory}"
			outside_webroot_directory="/var/www/outside_webroot/${asset_directory}"

			[ -L "${link_directory}" ] && "${UNLINK}" "${link_directory}"
			if [ -d "${link_directory}" ]
			then
				[ -d "${outside_webroot_directory}" ] || "${MKDIR}" -p "${outside_webroot_directory}"
				"${MV}" "${link_directory}"/* "${outside_webroot_directory}/" 2>/dev/null || true
				"${RM}" -rf "${link_directory}"
			else
				"${MKDIR}" -p "${outside_webroot_directory}"
			fi

			"${CHOWN}" -R www-data:www-data "${outside_webroot_directory}"
			"${CHMOD}" 750 "${outside_webroot_directory}"
			"${LN}" -s "${outside_webroot_directory}" "${link_directory}"
		done
	fi
fi

directories="$(${GREP} "^DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} -e 's/^DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' -e 's/:/ /g')"
for directory in ${directories}
do
	[ -d "/var/www/outside_webroot/${directory}" ] || "${MKDIR}" -p "/var/www/outside_webroot/${directory}"
	"${CHOWN}" www-data:www-data "/var/www/outside_webroot/${directory}"
	"${CHMOD}" 750 "/var/www/outside_webroot/${directory}"

	[ -f "${webroot_directory}/${directory}" ] && "${RM}" -f "${webroot_directory}/${directory}"
	[ -L "${webroot_directory}/${directory}" ] && "${UNLINK}" "${webroot_directory}/${directory}"
	"${LN}" -s "/var/www/outside_webroot/${directory}" "${webroot_directory}/${directory}"
done

directories="$(${GREP} "^DIRECTORIES_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} -e 's/^DIRECTORIES_OUTSIDE_WEBROOT://g' -e 's/:/ /g')"
for directory in ${directories}
do
	[ -d "/var/www/outside_webroot/${directory}" ] || "${MKDIR}" -p "/var/www/outside_webroot/${directory}"
	"${CHOWN}" www-data:www-data "/var/www/outside_webroot/${directory}"
	"${CHMOD}" 750 "/var/www/outside_webroot/${directory}"
done

[ -d /var/www/outside_webroot/tmp ] || "${MKDIR}" -p /var/www/outside_webroot/tmp
"${CHOWN}" -R www-data:www-data /var/www/outside_webroot

# Block PHP execution inside all outside-webroot directories
for directory in /var/www/outside_webroot/*
do
	[ -d "${directory}" ] || continue
	"${PRINTF}" '<FilesMatch "\\.php$">\n    Require all denied\n</FilesMatch>\n' > "${directory}/.htaccess"
	"${CHOWN}" www-data:www-data "${directory}/.htaccess"
	"${CHMOD}" 440 "${directory}/.htaccess"
done

if [ -f "${HOME}/application/configuration/cms/moodle/htaccess.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/moodle/htaccess.txt" "${webroot_directory}/.htaccess"
	"${CHOWN}" root:www-data "${webroot_directory}/.htaccess"
	"${CHMOD}" 440 "${webroot_directory}/.htaccess"
fi

if [ ! -f "${webroot_directory}/robots.txt" ] && [ -f "${HOME}/application/configuration/cms/moodle/robots.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/moodle/robots.txt" "${webroot_directory}/robots.txt"
	"${CHOWN}" www-data:www-data "${webroot_directory}/robots.txt"
	"${CHMOD}" 440 "${webroot_directory}/robots.txt"
fi

# Ensure Moodle background cron is active
"${PRINTF}" '* * * * * www-data /usr/bin/php %s/admin/cli/cron.php >/dev/null 2>&1\n' "${webroot_directory}" > /etc/cron.d/moodle-cron
"${CHMOD}" 644 /etc/cron.d/moodle-cron

if "${PHP}" -ln "${config_file}" >/dev/null 2>&1
then
	"${SUDO}" -u www-data "${PHP}" "${webroot_directory}/admin/cli/upgrade.php" --non-interactive
	"${SUDO}" -u www-data "${PHP}" "${webroot_directory}/admin/cli/purge_caches.php" || true
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET"
	[ -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ] && "${RM}" -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
else
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy moodle configuration file to the live location during application initiation" "ERROR"
	exit 1
fi
