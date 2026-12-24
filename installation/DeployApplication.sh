#!/bin/sh
#: Name:        DeployApplication.sh
#: Purpose:     Top-level application dispatcher for The Wintersys Agile Deployment Toolkit
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.1
set -eu

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]; then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

APP_DIR="${HOME}/installation/applications"
APPLICATION_TYPE="$("${extract_config_value_script}" 'APPLICATIONTYPE')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
SITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME' 2>/dev/null || printf '%s' "${WEBSITE_URL}")"

DB_NAME="$("${extract_config_value_script}" 'DBNAME')"
DB_USER="$("${extract_config_value_script}" 'DBUSERNAME')"
DB_PASS="$("${extract_config_value_script}" 'DBPASSWORD')"
DB_HOST="$("${extract_config_value_script}" 'DBHOST' 2>/dev/null || printf '127.0.0.1')"
DB_SSL_CA="$("${extract_config_value_script}" 'DBSSLCA' 2>/dev/null || true)"

ADMIN_USER="$("${extract_config_value_script}" 'ADMINUSERNAME' 2>/dev/null || printf 'admin')"
ADMIN_PASS="$("${extract_config_value_script}" 'ADMINPASSWORD')"
ADMIN_EMAIL="$("${extract_config_value_script}" 'ADMINEMAIL')"

SITE_URL="https://${WEBSITE_URL}"

set --
if [ -n "${DB_SSL_CA}" ] && [ -r "${DB_SSL_CA}" ]; then
	set -- --db-ssl-ca "${DB_SSL_CA}"
fi

case "${APPLICATION_TYPE}" in
	joomla)
		exec "${APP_DIR}/DeployJoomla.sh" \
			--webroot "/var/www/html/joomla" \
			--site-name "${SITE_NAME}" \
			--admin-username "${ADMIN_USER}" \
			--admin-password "${ADMIN_PASS}" \
			--admin-email "${ADMIN_EMAIL}" \
			--db-host "${DB_HOST}" \
			--db-name "${DB_NAME}" \
			--db-user "${DB_USER}" \
			--db-pass "${DB_PASS}" \
			"$@"
		;;
	wordpress)
		exec "${APP_DIR}/DeployWordpress.sh" \
			--url "${SITE_URL}" \
			--webroot "/var/www/html/wordpress" \
			--site-title "${SITE_NAME}" \
			--admin-user "${ADMIN_USER}" \
			--admin-password "${ADMIN_PASS}" \
			--admin-email "${ADMIN_EMAIL}" \
			--db-host "${DB_HOST}" \
			--db-name "${DB_NAME}" \
			--db-user "${DB_USER}" \
			--db-pass "${DB_PASS}" \
			"$@"
		;;
	drupal|drupal-cms)
		exec "${APP_DIR}/DeployDrupal.sh" \
			--flavour "${APPLICATION_TYPE}" \
			--webroot "/var/www/html/${APPLICATION_TYPE}" \
			--site-name "${SITE_NAME}" \
			--admin-user "${ADMIN_USER}" \
			--admin-password "${ADMIN_PASS}" \
			--admin-email "${ADMIN_EMAIL}" \
			--db-host "${DB_HOST}" \
			--db-name "${DB_NAME}" \
			--db-user "${DB_USER}" \
			--db-pass "${DB_PASS}" \
			"$@"
		;;
	moodle)
		exec "${APP_DIR}/DeployMoodle.sh" \
			--url "${SITE_URL}" \
			--webroot "/var/www/html/moodle" \
			--dataroot "/var/moodledata" \
			--full-name "${SITE_NAME}" \
			--short-name "${ADMIN_USER}" \
			--admin-user "${ADMIN_USER}" \
			--admin-password "${ADMIN_PASS}" \
			--admin-email "${ADMIN_EMAIL}" \
			--db-host "${DB_HOST}" \
			--db-name "${DB_NAME}" \
			--db-user "${DB_USER}" \
			--db-pass "${DB_PASS}" \
			"$@"
		;;
	*)
		echo "ERROR: Unsupported APPLICATIONTYPE: ${APPLICATION_TYPE}" >&2
		exit 1
		;;
esac

