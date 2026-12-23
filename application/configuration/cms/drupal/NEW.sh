#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     Configure Drupal settings.php & outside-webroot links from a backup deployment
#: Author:      Peter Winter
#: Date:        23/12/2026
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
get_ip_script="${HOME}/utilities/processing/GetIP.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

set -x

[ -d "${HOME}/logs/drupal_configuration" ] || "${MKDIR}" -p "${HOME}/logs/drupal_configuration"

log_file="drupal_configuration_out"
err_file="drupal_configuration_err"

if [ ! -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/drupal_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/drupal_configuration/${err_file}"
fi

exec 1>>"${HOME}/logs/drupal_configuration/${log_file}"
exec 2>>"${HOME}/logs/drupal_configuration/${err_file}"

# Extract webroot directory and optional subdirectory (e.g. 'web' for Composer-based Drupal)
webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
webroot_subdirectory="$(${GREP} "^WEBROOT_SUBDIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"

archived_webroot_directory=""
[ -f /var/www/html/wr.dat ] && archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ -n "${archived_webroot_directory}" ]
then
	webroot_directory="${archived_webroot_directory}"
fi
[ -n "${webroot_directory}" ] || webroot_directory="/var/www/html/drupal"

if [ -n "${webroot_subdirectory}" ]
then
	live_webroot="${webroot_directory}/${webroot_subdirectory}"
else
	live_webroot="${webroot_directory}"
fi

# Verify backup application type matches template
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
if [ -f /var/www/html/dba.dat ] && [ "$(${CAT} /var/www/html/dba.dat)" != "$(${ECHO} "${APPLICATION}" | ${TR} '[:lower:]' '[:upper:]')" ]
then
	"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
fi

# Preserve a reference copy of default.settings.php
if [ -f "${live_webroot}/sites/default/default.settings.php" ]
then
	"${CP}" "${live_webroot}/sites/default/default.settings.php" /var/www/html/settings.php.default
	"${CHOWN}" www-data:www-data /var/www/html/settings.php.default
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" -p /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

config_file="$(${GREP} "^CONFIG_FILE:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
[ -n "${config_file}" ] || config_file="/var/www/outside_webroot/settings.php"

[ -f "${config_file}" ] && "${RM}" -f "${config_file}"
[ -L "${live_webroot}/sites/default/settings.php" ] && "${RM}" -f "${live_webroot}/sites/default/settings.php"

# Read archived database prefix from backup webroot
if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix=""
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
fi
DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

tls_cert="''"
verify_tls_cert="FALSE"
database_credentials_file="${HOME}/application/configuration/cms/drupal/database_credentials_mysql.dat"

if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Maria)" = "1" ] || \
   [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Maria)" = "1" ] || \
   [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:MySQL)" = "1" ] || \
   [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:MySQL)" = "1" ]
then
	driver="mysql"
	database_credentials_file="${HOME}/application/configuration/cms/drupal/database_credentials_mysql.dat"
	if [ -f "${HOME}/runtime/DBaaS_CERT" ]
	then
		"${CP}" "${HOME}/runtime/DBaaS_CERT" /var/www/outside_webroot/DBaaS_CERT
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
		"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
		tls_cert="/var/www/outside_webroot/DBaaS_CERT"
		verify_tls_cert="TRUE"
	fi
elif [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || \
     [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
then
	driver="pgsql"
	database_credentials_file="${HOME}/application/configuration/cms/drupal/database_credentials_pgsql.dat"
fi

username="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:username" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"
database="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:database" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"
collation="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:collation" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"

"${CP}" "${database_credentials_file}" "${HOME}/runtime/database_credentials.dat"

"${SED}" -i \
	-e "s|XXXXDATABASE_NAMEXXXX|${database}|g" \
	-e "s|XXXXDATABASE_USERNAMEXXXX|${username}|g" \
	-e "s|XXXXDATABASE_PASSWORDXXXX|${password}|g" \
	-e "s|XXXXDATABASE_HOSTXXXX|${HOST}|g" \
	-e "s|XXXXDATABASE_PORTXXXX|${DB_PORT}|g" \
	-e "s|XXXXDATABASE_DRIVERXXXX|${driver}|g" \
	-e "s|XXXXDATABASE_PREFIXXXXX|${dbprefix}|g" \
	-e "s|XXXXDATABASE_COLLATIONXXXX|${collation}|g" \
	-e "s|XXXXTLS_CERTXXXX|${tls_cert}|g" \
	-e "s|XXXXVERIFY_TLS_CERTXXXX|${verify_tls_cert}|g" \
	"${HOME}/runtime/database_credentials.dat"

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION' | "${SED}" 's/\.//g')"
if [ "${PHP_VERSION}" -ge "85" ]
then
	"${SED}" -i '/XXXXPHP8.4_AND_DOWNXXXX/d' "${HOME}/runtime/database_credentials.dat"
	"${SED}" -i 's/XXXXPHP8.5_AND_UPXXXX//g' "${HOME}/runtime/database_credentials.dat"
else
	"${SED}" -i '/XXXXPHP8.5_AND_UPXXXX/d' "${HOME}/runtime/database_credentials.dat"
	"${SED}" -i 's/XXXXPHP8.4_AND_DOWNXXXX//g' "${HOME}/runtime/database_credentials.dat"
fi

# Build fresh settings.php from default.settings.php
"${CP}" "${live_webroot}/sites/default/default.settings.php" "${live_webroot}/sites/default/settings.php"
"${CHOWN}" www-data:www-data "${live_webroot}/sites/default/settings.php"
"${CAT}" "${HOME}/runtime/database_credentials.dat" >> "${live_webroot}/sites/default/settings.php"

hash_salt="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:hash_salt" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"
"${SED}" -i "s|\$settings.*hash_salt.*;|\$settings['hash_salt'] = '${hash_salt}';|" "${live_webroot}/sites/default/settings.php"
"${ECHO}" "\$settings['config_sync_directory'] = 'sites/default/files/sync';" >> "${live_webroot}/sites/default/settings.php"
"${GREP}" "ADDITIONAL_SETTING:" "${HOME}/runtime/application.dat" | "${AWK}" -F':' '{print $NF}' >> "${live_webroot}/sites/default/settings.php" || true

# Cross-webserver /index.php URI normalization (fixes Drupal issue #3145126 on NGINX, Apache & Lighttpd)
"${CAT}" >> "${live_webroot}/sites/default/settings.php" <<'PHP'
if (isset($_SERVER['REQUEST_URI']) && strpos($_SERVER['REQUEST_URI'], '/index.php') === 0) {
  $_SERVER['REQUEST_URI'] = substr($_SERVER['REQUEST_URI'], 10) ?: '/';
}
if (isset($_SERVER['SCRIPT_NAME']) && strpos($_SERVER['SCRIPT_NAME'], '/index.php') !== false) {
  $_SERVER['SCRIPT_NAME'] = '/index.php';
}
PHP

for dir in "${webroot_directory}/private" "${live_webroot}/sites/default/files/sync"
do
	if [ ! -d "${dir}" ]
	then
		"${MKDIR}" -p "${dir}"
		"${CHOWN}" -R www-data:www-data "${dir}"
		"${CHMOD}" -R 750 "${dir}"
	fi
done

private_ip="$("${get_ip_script}")"
BUILD_MACHINE_IP="$("${extract_config_value_script}" 'BUILDMACHINEIP')"
"${SED}" -i \
	-e "s|XXXXBUILD_MACHINE_IPXXXX|${BUILD_MACHINE_IP}|g" \
	-e "s|XXXXPRIVATE_IPXXXX|${private_ip}|g" \
	"${live_webroot}/sites/default/settings.php"

"${ECHO}" "DRUPAL" > /var/www/html/dba.dat
"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat /var/www/html/wr.dat

website_name="$(${GREP} "WEBSITE_NAME:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}' | "${SED}" 's/^[[:space:]]*//')"
if [ -n "${website_name}" ]
then
	"${SUDO}" -u www-data "${DRUSH}" --root="${live_webroot}" config:set system.site name "${website_name}" -y
fi

# Link outside-webroot asset directories
if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:0)" != "1" ]
then
	assets_directories_to_link="$(${GREP} "^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} 's/ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"
	for asset_directory in ${assets_directories_to_link}
	do
		link_directory="${live_webroot}/${asset_directory}"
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

directories="$(${GREP} "^DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} 's/DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"
for directory in ${directories}
do
	[ -d "/var/www/outside_webroot/${directory}" ] || "${MKDIR}" -p "/var/www/outside_webroot/${directory}"
	"${CHOWN}" www-data:www-data "/var/www/outside_webroot/${directory}"
	"${CHMOD}" 750 "/var/www/outside_webroot/${directory}"

	[ -f "${live_webroot}/${directory}" ] && "${RM}" -f "${live_webroot}/${directory}"
	[ -L "${live_webroot}/${directory}" ] && "${UNLINK}" "${live_webroot}/${directory}"
	"${LN}" -s "/var/www/outside_webroot/${directory}" "${live_webroot}/${directory}"
done

directories="$(${GREP} "^DIRECTORIES_OUTSIDE_WEBROOT:" "${HOME}/runtime/application.dat" | ${SED} 's/DIRECTORIES_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"
for directory in ${directories}
do
	[ -d "/var/www/outside_webroot/${directory}" ] || "${MKDIR}" -p "/var/www/outside_webroot/${directory}"
	"${CHOWN}" www-data:www-data "/var/www/outside_webroot/${directory}"
	"${CHMOD}" 750 "/var/www/outside_webroot/${directory}"
done

session_save_path="$(${GREP} "^CONFIG_PHP_INI:" "${HOME}/runtime/application.dat" | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"
if [ -n "${session_save_path}" ] && [ ! -d "${session_save_path}" ]
then
	"${MKDIR}" -p "${session_save_path}"
	"${CHOWN}" www-data:www-data "${session_save_path}"
	"${CHMOD}" 770 "${session_save_path}"
fi

"${CHOWN}" -R www-data:www-data /var/www/outside_webroot

if [ -f "${HOME}/application/configuration/cms/drupal/htaccess-private.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/drupal/htaccess-private.txt" "${webroot_directory}/private/.htaccess"
	"${CHOWN}" www-data:www-data "${webroot_directory}/private/.htaccess"
	"${CHMOD}" 440 "${webroot_directory}/private/.htaccess"
fi

if [ -f "${HOME}/application/configuration/cms/drupal/htaccess-tmp.txt" ] && [ -d /var/www/outside_webroot/tmp ]
then
	"${CP}" "${HOME}/application/configuration/cms/drupal/htaccess-tmp.txt" /var/www/outside_webroot/tmp/.htaccess
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/tmp/.htaccess
	"${CHMOD}" 440 /var/www/outside_webroot/tmp/.htaccess
fi

if [ ! -f "${live_webroot}/robots.txt" ] && [ -f "${HOME}/application/configuration/cms/drupal/robots.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/drupal/robots.txt" "${live_webroot}/robots.txt"
	"${CHOWN}" www-data:www-data "${live_webroot}/robots.txt"
	"${CHMOD}" 440 "${live_webroot}/robots.txt"
fi

# Block PHP execution inside all outside-webroot upload/asset directories
"${FIND}" /var/www/outside_webroot -maxdepth 1 -mindepth 1 -type d -print0 | while IFS= read -r -d '' directory
do
	"${PRINTF}" '<FilesMatch "\\.php$">\n\tRequire all denied\n</FilesMatch>\n' > "${directory}/.htaccess"
	"${CHOWN}" www-data:www-data "${directory}/.htaccess"
	"${CHMOD}" 440 "${directory}/.htaccess"
done

# Move active settings.php outside webroot and symlink it into sites/default/
"${MV}" "${live_webroot}/sites/default/settings.php" "${config_file}"
"${LN}" -s "${config_file}" "${live_webroot}/sites/default/settings.php"
"${CHOWN}" www-data:www-data "${config_file}"
"${CHMOD}" 440 "${config_file}"

if "${PHP}" -ln "${config_file}" >/dev/null 2>&1
then
	"${SUDO}" -u www-data "${DRUSH}" --root="${live_webroot}" cache:rebuild || true
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET"
	[ -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ] && "${RM}" -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
else
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
	"${send_email_script}" "CONFIGURATION FILE INVALID" "Generated Drupal settings.php failed PHP syntax validation" "ERROR"
	exit 1
fi
