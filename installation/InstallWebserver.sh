#!/bin/sh
set -eu

if [ -r /home/homedir.dat ]
then
    HOME=$(cat /home/homedir.dat)
    [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
    if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
    then
        ${GREP:-grep} '^#:' "$0" | ${CUT:-cut} -c 4-
        exit 0
    fi
fi

get_from_datastore_script="${HOME}/services/datastore/operations/GetFromDatastore.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
install_webserver_script="${HOME}/runtime/installedsoftware/InstallWebserver.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"

WEBSITE_URL=$(${extract_config_value_script} WEBSITEURL)
SSL_GENERATION_SERVICE=$(${extract_config_value_script} SSLGENERATIONSERVICE)
DNS_CHOICE=$(${extract_config_value_script} DNSCHOICE)
WEBSERVER_CHOICE=$(${extract_config_value_script} WEBSERVERCHOICE || echo "nginx")
APPLICATION=$(${extract_config_value_script} APPLICATION || echo "joomla")

service_token=""
if [ "${SSL_GENERATION_SERVICE}" = "LETSENCRYPT" ]
then
    service_token="lets"
elif [ "${SSL_GENERATION_SERVICE}" = "ZEROSSL" ]
then
    service_token="zero"
fi

ssl_bucket=$(${ECHO} "${WEBSITE_URL}" | ${SED} 's/\./-/g')
ssl_bucket="${ssl_bucket}-${DNS_CHOICE}-${service_token}-ssl"

SSL_DIR="${HOME}/ssl/live/${WEBSITE_URL}"
CERT_FILE="${SSL_DIR}/fullchain.pem"
KEY_FILE="${SSL_DIR}/privkey.pem"

${ECHO} "${0} $(${DATE}): Setting up the SSL certificates and keys"

[ -d "${SSL_DIR}" ] || ${MKDIR} -p "${SSL_DIR}"

${ECHO} "${0} Configuring SSL certificate"
count=0
while [ ${count} -lt 5 ] && { [ ! -s "${CERT_FILE}" ] || [ ! -s "${KEY_FILE}" ]; }
do
    ${get_from_datastore_script} ssl fullchain.pem "${SSL_DIR}" || true
    ${get_from_datastore_script} ssl privkey.pem "${SSL_DIR}" || true
    count=$((count + 1))
    [ -s "${CERT_FILE}" ] && [ -s "${KEY_FILE}" ] && break
    sleep 2
done

if [ ! -s "${CERT_FILE}" ] || [ ! -s "${KEY_FILE}" ]
then
    ${send_email_script} "SSL CERTIFICATES NOT SUCCESSFULLY INSTALLED" "The ssl certificates for a webserver have not been successfully installed" "ERROR"
    exit 1
fi

${CHOWN} -R www-data:www-data "${HOME}/ssl"
${CHMOD} 750 "${HOME}/ssl" "${HOME}/ssl/live" "${SSL_DIR}"
${CHMOD} 640 "${CERT_FILE}"
${CHMOD} 400 "${KEY_FILE}"

# Strip www. if present so both www and apex domain are covered in server_name
APEX_DOMAIN=$(${ECHO} "${WEBSITE_URL}" | ${SED} 's/^www\.//')
if [ "${WEBSITE_URL}" != "${APEX_DOMAIN}" ]
then
    SERVER_NAMES="${WEBSITE_URL} ${APEX_DOMAIN}"
else
    SERVER_NAMES="${WEBSITE_URL}"
fi

# Normalize webserver and application names to lowercase
WEBSERVER_LOWER=$(${ECHO} "${WEBSERVER_CHOICE}" | ${TR:-tr} '[:upper:]' '[:lower:]')
APP_LOWER=$(${ECHO} "${APPLICATION}" | ${TR:-tr} '[:upper:]' '[:lower:]')
WEBROOT="/var/www/html/${APP_LOWER}"

case "${WEBSERVER_LOWER}" in
    nginx)
        ${HOME}/installation/nginx/InstallNginx.sh \
            --flavour nginx \
            --driver source \
            --webroot "${WEBROOT}" \
            --app "${APP_LOWER}" \
            --server-name "${SERVER_NAMES}" \
            --ssl-cert "${CERT_FILE}" \
            --ssl-key "${KEY_FILE}"
        ;;
    apache|apache2)
        ${HOME}/installation/apache/InstallApache.sh \
            --driver nala \
            --webroot "${WEBROOT}" \
            --app "${APP_LOWER}" \
            --server-name "${SERVER_NAMES}" \
            --ssl-cert "${CERT_FILE}" \
            --ssl-key "${KEY_FILE}"
        ;;
    lighttpd)
        ${HOME}/installation/lighttpd/InstallLighttpd.sh \
            --driver nala \
            --webroot "${WEBROOT}" \
            --app "${APP_LOWER}" \
            --server-name "${SERVER_NAMES}" \
            --ssl-cert "${CERT_FILE}" \
            --ssl-key "${KEY_FILE}"
        ;;
    *)
        ${ECHO} "${0} $(${DATE}): Unsupported webserver choice: ${WEBSERVER_CHOICE}" >&2
        ${send_email_script} "UNSUPPORTED WEBSERVER" "The webserver choice ${WEBSERVER_CHOICE} is not supported." "ERROR"
        exit 1
        ;;
esac

# Remove placeholder index.html unless the deployed application requires it
case "${APP_LOWER}" in
    html|static|custom)
        ${ECHO} "${0} $(${DATE}): Keeping index.html for ${APP_LOWER} application"
        ;;
    *)
        if [ -f "${WEBROOT}/index.html" ] && [ -f "${WEBROOT}/index.php" ]
        then
            ${ECHO} "${0} $(${DATE}): Removing ${WEBROOT}/index.html so index.php is served"
            ${RM:-rm} -f "${WEBROOT}/index.html"
        fi
        ;;
esac

${TOUCH} "${install_webserver_script}"

