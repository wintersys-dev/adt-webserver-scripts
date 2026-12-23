#!/bin/sh
#: Name:        InitialiseApplicationConfiguration.sh
#: Purpose:     Configure Joomla configuration.php & outside-webroot links from a backup deployment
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

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"

[ -d "${HOME}/logs/joomla_configuration" ] || "${MKDIR}" -p "${HOME}/logs/joomla_configuration"

log_file="joomla_configuration_out"
err_file="joomla_configuration_err"

if [ ! -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ]
then
	"${ECHO}" "Log file is at: ${HOME}/logs/joomla_configuration/${log_file}"
	"${ECHO}" "Error file is at: ${HOME}/logs/joomla_configuration/${err_file}"
fi

exec 1>>"${HOME}/logs/joomla_configuration/${log_file}"
exec 2>>"${HOME}/logs/joomla_configuration/${err_file}"

# Extract webroot directory and fall back to archived wr.dat or default
webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"

archived_webroot_directory=""
[ -f /var/www/html/wr.dat ] && archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ -n "${archived_webroot_directory}" ]
then
	webroot_directory="${archived_webroot_directory}"
fi
[ -n "${webroot_directory}" ] || webroot_directory="/var/www/html/joomla"

# Verify backup application type matches template
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
if [ -f /var/www/html/dba.dat ] && [ "$(${CAT} /var/www/html/dba.dat)" != "$("${PRINTF}" '%s\n' "${APPLICATION}" | ${TR} '[:lower:]' '[:upper:]')" ]
then
	"${send_email_script}" "APPLICATION TYPE MISMATCH" "Your template thinks it is a different application type to your webroot" "ERROR"
fi

# Preserve a copy of configuration.php-dist if present
if [ -f "${webroot_directory}/installation/configuration.php-dist" ]
then
	"${CP}" "${webroot_directory}/installation/configuration.php-dist" /var/www/html/configuration.php.default
	"${CHOWN}" www-data:www-data /var/www/html/configuration.php.default
fi

if [ ! -d /var/www/outside_webroot ]
then
	"${MKDIR}" -p /var/www/outside_webroot
	"${CHOWN}" www-data:www-data /var/www/outside_webroot
	"${CHMOD}" 750 /var/www/outside_webroot
fi

config_file="$(${GREP} "^CONFIG_FILE:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
[ -n "${config_file}" ] || config_file="/var/www/outside_webroot/configuration.php"

[ -f "${config_file}" ] && "${RM}" -f "${config_file}"
[ -L "${webroot_directory}/configuration.php" ] && "${RM}" -f "${webroot_directory}/configuration.php"

session_save_path="$(${GREP} "^CONFIG_PHP_INI:" "${HOME}/runtime/application.dat" | ${SED} 's/:/ /g' | "${GREP}" -o '[^[:space:]]*session.save_path[^[:space:]]*' | "${AWK}" -F'=' '{print $NF}')"
if [ -n "${session_save_path}" ] && [ ! -d "${session_save_path}" ]
then
	"${MKDIR}" -p "${session_save_path}"
	"${CHOWN}" www-data:www-data "${session_save_path}"
	"${CHMOD}" 770 "${session_save_path}"
fi

# Read archived database prefix from backup webroot
if [ -f /var/www/html/dbp.dat ]
then
	dbprefix="$(${CAT} /var/www/html/dbp.dat)"
else
	dbprefix="jos_"
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
fi
DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

driver="mysqli"
if [ "$("${check_config_value_script}" DATABASEDBaaSINSTALLATIONTYPE:Postgres)" = "1" ] || \
   [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:Postgres)" = "1" ]
then
	driver="pgsql"
fi

user="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:user=" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}' | "${SED}" "s/'//g")"
password="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:password=" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}' | "${SED}" "s/'//g")"
db="$(${GREP} "^MANDATORY_INDIVIDUAL_SETTING:db=" "${HOME}/runtime/application.dat" | ${AWK} -F'=' '{print $NF}' | "${SED}" "s/'//g")"

if [ -f /var/www/html/configuration.php.default ]
then
	[ -f "${webroot_directory}/configuration.php" ] && "${RM}" -f "${webroot_directory}/configuration.php"
	"${CP}" /var/www/html/configuration.php.default "${webroot_directory}/configuration.php"
	"${CHOWN}" root:www-data "${webroot_directory}/configuration.php"
	"${CHMOD}" 660 "${webroot_directory}/configuration.php"
fi

secret="$(${OPENSSL} rand -base64 32 | ${TR} -cd 'a-zA-Z0-9' | "${CUT}" -b 1-16 | "${TR}" '[:upper:]' '[:lower:]')"

"${SED}" -i \
	-e "s|\$host =.*$|\$host = '${HOST}:${DB_PORT}';|" \
	-e "s|\$dbprefix =.*$|\$dbprefix = '${dbprefix}';|" \
	-e "s|\$secret =.*$|\$secret = '${secret}';|" \
	-e "s|\$user =.*$|\$user = '${user}';|" \
	-e "s|\$password =.*$|\$password = '${password}';|" \
	-e "s|\$db =.*$|\$db = '${db}';|" \
	-e "s|\$dbtype =.*$|\$dbtype = '${driver}';|" \
	"${webroot_directory}/configuration.php"

if [ -f "${HOME}/runtime/DBaaS_CERT" ]
then
	"${CP}" "${HOME}/runtime/DBaaS_CERT" /var/www/outside_webroot/DBaaS_CERT
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/DBaaS_CERT
	"${CHMOD}" 440 /var/www/outside_webroot/DBaaS_CERT
	"${SED}" -i \
		-e "s|\$dbencryption =.*$|\$dbencryption = 2;|" \
		-e "s|\$dbsslverifyservercert =.*$|\$dbsslverifyservercert = true;|" \
		-e "s|\$dbsslca =.*$|\$dbsslca = '/var/www/outside_webroot/DBaaS_CERT';|" \
		"${webroot_directory}/configuration.php"
else
	"${SED}" -i "s|\$dbencryption =.*$|\$dbencryption = 0;|" "${webroot_directory}/configuration.php"
fi
"${ECHO}" "JOOMLA" > /var/www/html/dba.dat
"${ECHO}" "${webroot_directory}" > /var/www/html/wr.dat
"${CHOWN}" www-data:www-data /var/www/html/dba.dat /var/www/html/wr.dat

# Apply INDIVIDUAL_SETTING overrides safely (preserving spaces in values)
"${GREP}" "^INDIVIDUAL_SETTING:" "${HOME}/runtime/application.dat" | "${SED}" -e 's/^INDIVIDUAL_SETTING://g' | while IFS= read -r setting
do
	[ -n "${setting}" ] || continue
	label="$(${ECHO} "${setting}" | ${AWK} -F'=' '{print $1}')"
	value="$(${ECHO} "${setting}" | ${CUT} -d'=' -f2-)"

	if [ -n "${label}" ] && [ -n "${value}" ]
	then
		if "${GREP}" -q "\$${label} =" "${webroot_directory}/configuration.php"
		then
			"${SED}" -i "s|\$${label} =.*$|\$${label} = ${value};|" "${webroot_directory}/configuration.php"
		else
			"${SED}" -i "\$ i\\        public \$${label} = ${value};" "${webroot_directory}/configuration.php"
		fi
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

if [ ! -f "${webroot_directory}/.htaccess" ] && [ -f "${webroot_directory}/htaccess.txt" ]
then
	"${CP}" "${webroot_directory}/htaccess.txt" "${webroot_directory}/.htaccess"
fi

if [ -f "${webroot_directory}/.htaccess" ]
then
	"${CHOWN}" www-data:www-data "${webroot_directory}/.htaccess"
	"${CHMOD}" 440 "${webroot_directory}/.htaccess"
fi

# Block PHP execution inside all outside-webroot upload/asset directories
"${FIND}" /var/www/outside_webroot -maxdepth 1 -mindepth 1 -type d -print0 | while IFS= read -r -d '' directory
do
	"${PRINTF}" '<FilesMatch "\\.php$">\n    Require all denied\n</FilesMatch>\n' > "${directory}/.htaccess"
	"${CHOWN}" www-data:www-data "${directory}/.htaccess"
	"${CHMOD}" 440 "${directory}/.htaccess"
done

if [ ! -f "${webroot_directory}/robots.txt" ] && [ -f "${HOME}/application/configuration/cms/joomla/robots.txt" ]
then
	"${CP}" "${HOME}/application/configuration/cms/joomla/robots.txt" "${webroot_directory}/robots.txt"
	"${CHOWN}" www-data:www-data "${webroot_directory}/robots.txt"
	"${CHMOD}" 440 "${webroot_directory}/robots.txt"
fi

# Move active configuration.php outside webroot and symlink it back
"${MV}" "${webroot_directory}/configuration.php" "${config_file}"
"${LN}" -s "${config_file}" "${webroot_directory}/configuration.php"
"${CHOWN}" www-data:www-data "${config_file}"
"${CHMOD}" 440 "${config_file}"

if "${PHP}" -ln "${config_file}" >/dev/null 2>&1
then
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET"
	[ -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED" ] && "${RM}" -f "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
else
	"${TOUCH}" "${HOME}/runtime/INITIAL_CONFIG_SET_FAILED"
	"${send_email_script}" "CONFIGURATION FILE ABSENT" "Failed to copy joomla configuration file to the live location during application initiation" "ERROR"
	exit 1
fi
