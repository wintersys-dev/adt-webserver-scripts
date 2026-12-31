#!/bin/sh
#: Name:        InstallWebserver.sh
#: Purpose:     Fetches SSL certificates from datastore and runs both the configured webserver
#:              installer and vhost/SSL configurator sequentially.
#: Author:      Peter Winter
#: Date:        29/12/2026
#: Version:     1.1
set -eu

if [ -r /home/homedir.dat ]
then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
	if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
	then
		"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
		exit 0
	fi
fi

die() {
	"${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2
	exit 1
}

get_from_datastore_script="${HOME}/services/datastore/operations/GetFromDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
#install_webserver_script="${HOME}/runtime/installedsoftware/InstallWebserver.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"

WEBSITE_URL="$("${extract_config_value_script}" WEBSITEURL)"
WEBSERVER_CHOICE="$("${extract_config_value_script}" WEBSERVERCHOICE || "${PRINTF:-printf}" 'nginx')"
APPLICATION="$("${extract_config_value_script}" APPLICATION || "${PRINTF:-printf}" 'joomla')"

SSL_DIR="${HOME}/ssl/live/${WEBSITE_URL}"
CERT_FILE="${SSL_DIR}/fullchain.pem"
KEY_FILE="${SSL_DIR}/privkey.pem"

"${PRINTF:-printf}" "%s %s: Setting up the SSL certificates and keys\n" "$0" "$("${DATE:-date}")"

[ -d "${SSL_DIR}" ] || "${MKDIR:-mkdir}" -p "${SSL_DIR}"

"${PRINTF:-printf}" "%s Configuring SSL certificate\n" "$0"
count=0
while [ "${count}" -lt 5 ] && { [ ! -s "${CERT_FILE}" ] || [ ! -s "${KEY_FILE}" ]; }
do
	"${get_from_datastore_script}" ssl fullchain.pem "${SSL_DIR}" || true
	"${get_from_datastore_script}" ssl privkey.pem "${SSL_DIR}" || true
	count=$((count + 1))
	[ -s "${CERT_FILE}" ] && [ -s "${KEY_FILE}" ] && break
	"${SLEEP:-sleep}" 2
done

if [ ! -s "${CERT_FILE}" ] || [ ! -s "${KEY_FILE}" ]
then
	"${send_email_script}" "SSL CERTIFICATES NOT SUCCESSFULLY INSTALLED" "The ssl certificates for a webserver have not been successfully installed" "ERROR"
	exit 1
fi

"${CHOWN:-chown}" -R www-data:www-data "${HOME}/ssl"
"${CHMOD:-chmod}" 750 "${HOME}/ssl" "${HOME}/ssl/live" "${SSL_DIR}"
"${CHMOD:-chmod}" 640 "${CERT_FILE}"
"${CHMOD:-chmod}" 400 "${KEY_FILE}"

# Strip www. if present so both www and apex domain are covered in server_name
APEX_DOMAIN="$("${PRINTF:-printf}" '%s' "${WEBSITE_URL}" | "${SED:-sed}" 's/^www\.//')"
if [ "${WEBSITE_URL}" != "${APEX_DOMAIN}" ]
then
	SERVER_NAMES="${WEBSITE_URL} ${APEX_DOMAIN}"
else
	SERVER_NAMES="${WEBSITE_URL}"
fi

# Normalize webserver and application names to lowercase
WEBSERVER_LOWER="$("${PRINTF:-printf}" '%s' "${WEBSERVER_CHOICE}" | "${TR:-tr}" '[:upper:]' '[:lower:]')"
[ "${WEBSERVER_LOWER}" = "apache2" ] && WEBSERVER_LOWER="apache"
APP_LOWER="$("${PRINTF:-printf}" '%s' "${APPLICATION}" | "${TR:-tr}" '[:upper:]' '[:lower:]')"
WEBROOT="/var/www/html/${APP_LOWER}"

case "${WEBSERVER_LOWER}" in
	nginx|apache|lighttpd) ;;
	*)
		"${PRINTF:-printf}" "%s %s: Unsupported webserver choice: %s\n" "$0" "$("${DATE:-date}")" "${WEBSERVER_CHOICE}" >&2
		"${send_email_script}" "UNSUPPORTED WEBSERVER" "The webserver choice ${WEBSERVER_CHOICE} is not supported." "ERROR"
		exit 1
		;;
esac

WEBSERVER_CONFIG="${HOME}/installation/${WEBSERVER_LOWER}/webserver.conf"
[ -r "${WEBSERVER_CONFIG}" ] || die "Missing webserver config: ${WEBSERVER_CONFIG}"

CMD_LINE="$("${GREP:-grep}" -vE '^[[:space:]]*(#|$)' "${WEBSERVER_CONFIG}" | "${HEAD:-head}" -n 1)"
[ -n "${CMD_LINE}" ] || die "No command defined in ${WEBSERVER_CONFIG}"

# Expand ${HOME} from webserver.conf and pass runtime deployment flags cleanly
eval "set -- ${CMD_LINE}"
INSTALL_BIN="$1"
shift
[ -x "${INSTALL_BIN}" ] || die "Webserver installer not executable: ${INSTALL_BIN}"

# 1. Run binary installer (skips cleanly if already installed in a golden snapshot)
"${INSTALL_BIN}" "$@" \
	--webroot "${WEBROOT}" \
	--app "${APP_LOWER}" \
	--server-name "${SERVER_NAMES}" \
	--ssl-cert "${CERT_FILE}" \
	--ssl-key "${KEY_FILE}"

# 2. Run companion vhost/SSL configurator (e.g., InstallApache.sh -> ConfigureApache.sh)
INSTALL_DIR="$(dirname "${INSTALL_BIN}")"
INSTALL_BASE="$(basename "${INSTALL_BIN}")"
CONFIG_BIN="${INSTALL_DIR}/Configure${INSTALL_BASE#Install}"

if [ -x "${CONFIG_BIN}" ]
then
	"${CONFIG_BIN}" "$@" \
		--webroot "${WEBROOT}" \
		--app "${APP_LOWER}" \
		--server-name "${SERVER_NAMES}" \
		--ssl-cert "${CERT_FILE}" \
		--ssl-key "${KEY_FILE}"
else
	die "Missing or non-executable webserver configurator: ${CONFIG_BIN}"
fi

# Remove placeholder index.html unless the deployed application requires it
case "${APP_LOWER}" in
	html|static|custom)
		"${PRINTF:-printf}" "%s %s: Keeping index.html for %s application\n" "$0" "$("${DATE:-date}")" "${APP_LOWER}"
		;;
	*)
		if [ -f "${WEBROOT}/index.html" ] && [ -f "${WEBROOT}/index.php" ]
		then
			"${PRINTF:-printf}" "%s %s: Removing %s/index.html so index.php is served\n" "$0" "$("${DATE:-date}")" "${WEBROOT}"
			"${RM:-rm}" -f "${WEBROOT}/index.html"
		fi
		;;
esac

#"${TOUCH:-touch}" "${install_webserver_script}"
