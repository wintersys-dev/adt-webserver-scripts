#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     Configure WordPress wp-config.php & outside-webroot links from a backup deployment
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
send_email_script="${HOME}/services/email/SendEmail.sh"

set -x

[ -d "${HOME}/logs/wordpress_configuration" ] || "${MKDIR}" -p "${HOME}/logs/wordpress_configuration"

log_file="wordpress_configuration_out"
err_file="wordpress_configuration_err"

if [ ! -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/wordpress_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/wordpress_configuration/${err_file}"
fi

exec 1>>"${HOME}/logs/wordpress_configuration/${log_file}"
exec 2>>"${HOME}/logs/wordpress_configuration/${err_file}"

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"

archived_webroot_directory=""
[ -f /var/www/html/wr.dat ] && archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ -n "${archived_webroot_directory}" ]
then
	webroot_directory="${archived_webroot_directory}"
fi
[ -n "${webroot_directory}" ] || webroot_directory="/var/www/html/wordpress"

APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
if [ -f /var/www/html/dba.dat ] && [ "$(${CAT} /var/www/html/dba.dat)" != "$(${ECHO} "${APPLICATION}" | ${TR} '[:lower:]' '[:upper:]')" ]
then
	"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
	exit 1
fi

if [ -f "${webroot_directory}/wp-config-sample.php" ]
then
	"${CP}" "${webroot_directory}/wp-config-sample.php" /var/www/html/wp-config.php.default
	"${CHOWN}" www-data:www-data /var/www/html/wp-config.php.default
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" -p /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

config_file="$(${GREP} "^CONFIG_FILE:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
[ -n "${config_file}" ] || config_file="/var/www/outside_webroot/wp-config.php"

[ -f "${config_file}" ] && "${RM}" -f "${config_file}"
[ -L "${webroot_directory}/wp-config.php" ] && "${RM}" -f "${webroot_directory}/wp-config.php"
[ -f "${webroot_directory}/wp-config.php" ] && "${RM}" -f "${webroot_directory}/wp-config.php"

if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix="wp_"
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
fi
DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
db_user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:DB_USER=" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"
db_password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:DB_PASSWORD=" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"
db_name="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:DB_NAME=" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}')"

"${SUDO}" -u www-data /usr/local/bin/wp config create \
	--dbuser="${db_user}" \
	--dbpass="${db_password}" \
	--dbname="${db_name}" \
	--dbhost="${HOST}:${DB_PORT}" \
	--dbprefix="${dbprefix}" \
	--config-file="${config_file}" \
	--skip-check \
	--path="${webroot_directory}"

if [ -f "${HOME}/runtime/DBaaS_CERT" ]
then
	"${CP}" "${HOME}/runtime/DBaaS_CERT" /var/www/outside_webroot/DBaaS_CERT
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
	"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	"${SUDO}" -u www-data /usr/local/bin/wp config set "MYSQL_CLIENT_FLAGS" "MYSQLI_CLIENT_SSL" --raw --config-file="${config_file}"
	"${SUDO}" -u www-data /usr/local/bin/wp config set "MYSQL_SSL_CA" "/var/www/outside_webroot/DBaaS_CERT" --config-file="${config_file}"
fi
"${LN}" -s "${config_file}" "${webroot_directory}/wp-config.php"
"${CHOWN}" www-data:www-data "${config_file}"
"${CHMOD}" 600 "${config_file}"

if [ "$(${SUDO} -u www-data /usr/local/bin/wp core is-installed --path="${webroot_directory}" 2>&1 | ${GREP} 'Error')" != "" ]
then
	"${send_email_script}" "DB Check failed" "Could not verify database during wordpress backup restoration" "ERROR"
fi

"${ECHO}" "WORDPRESS" > /var/www/html/dba.dat
"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat /var/www/html/wr.dat

# Apply INDIVIDUAL_SETTING (quoted) and INDIVIDUAL_SETTING_UNQUOTED (raw) safely
"${GREP}" "^INDIVIDUAL_SETTING:" "${HOME}/runtime/application.dat" | "${SED}" 's/^INDIVIDUAL_SETTING://g' | while IFS= read -r setting
do
	[ -n "${setting}" ] || continue
	label="$(${ECHO} "${setting}" | ${AWK} -F'=' '{print $1}')"
	value="$(${ECHO} "${setting}" | ${CUT} -d'=' -f2-)"
	if [ -n "${label}" ] && [ -n "${value}" ]
	then
		"${SUDO}" -u www-data /usr/local/bin/wp config set "${label}" "${value}" --config-file="${config_file}"
	fi
done

"${GREP}" "^INDIVIDUAL_SETTING_UNQUOTED:" "${HOME}/runtime/application.dat" | "${SED}" 's/^INDIVIDUAL_SETTING_UNQUOTED://g' | while IFS= read -r setting
do
	[ -n "${setting}" ] || continue
	label="$(${ECHO} "${setting}" | ${AWK} -F'=' '{print $1}')"
	value="$(${ECHO} "${setting}" | ${CUT} -d'=' -f2-)"
	if [ -n "${label}" ] && [ -n "${value}" ]
	then
		"${SUDO}" -u www-data /usr/local/bin/wp config set "${label}" "${value}" --raw --config-file="${config_file}"
	fi
done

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

"${CHOWN}" -R www-data:www-data /var/www/outside_webroot

if [ ! -f "${webroot_directory}/.htaccess" ] && [ -f "${HOME}/application/configuration/cms/wordpress/htaccess.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/wordpress/htaccess.txt" "${webroot_directory}/.htaccess"
fi

if [ -f "${webroot_directory}/.htaccess" ]
then
	"${CHOWN}" www-data:www-data "${webroot_directory}/.htaccess"
	"${CHMOD}" 440 "${webroot_directory}/.htaccess"
fi

# Block PHP execution inside wp-content/uploads and all outside-webroot upload directories
if [ -d "${webroot_directory}/wp-content/uploads" ]
then
	"${PRINTF}" '<FilesMatch "\\.php$">\n    Require all denied\n</FilesMatch>\n' > "${webroot_directory}/wp-content/uploads/.htaccess"
	"${CHOWN}" www-data:www-data "${webroot_directory}/wp-content/uploads/.htaccess"
	"${CHMOD}" 440 "${webroot_directory}/wp-content/uploads/.htaccess"
fi

for directory in /var/www/outside_webroot/*
do
	[ -d "${directory}" ] || continue
	"${PRINTF}" '<FilesMatch "\\.php$">\n    Require all denied\n</FilesMatch>\n' > "${directory}/.htaccess"
	"${CHOWN}" www-data:www-data "${directory}/.htaccess"
	"${CHMOD}" 440 "${directory}/.htaccess"
done

if [ ! -f "${webroot_directory}/robots.txt" ] && [ -f "${HOME}/application/configuration/cms/wordpress/robots.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/wordpress/robots.txt" "${webroot_directory}/robots.txt"
	"${CHOWN}" www-data:www-data "${webroot_directory}/robots.txt"
	"${CHMOD}" 440 "${webroot_directory}/robots.txt"
fi

"${CHMOD}" 440 "${config_file}"

if "${PHP}" -ln "${config_file}" >/dev/null 2>&1
then
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET"
	[ -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ] && "${RM}" -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
else
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy wordpress configuration file to the live location during application initiation" "ERROR"
	exit 1
fi
