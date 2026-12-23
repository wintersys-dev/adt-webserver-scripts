# 1. Install NGINX Mainline via Nala (HTTP only)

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

get_from_datastore_script="${HOME}/services/datastore/operations/GetFromDatastore.sh"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
SSL_GENERATION_SERVICE="$("${extract_config_value_script}" 'SSLGENERATIONSERVICE')"

if [ "${SSL_GENERATION_SERVICE}" = "LETSENCRYPT" ]
then
	service_token="lets"
elif [ "${SSL_GENERATION_SERVICE}" = "ZEROSSL" ]
then
	service_token="zero"
fi

ssl_bucket="$(${ECHO} ${WEBSITE_URL} | ${SED} 's/\./-/g')"
ssl_bucket="${ssl_bucket}-${DNS_CHOICE}-${service_token}-ssl"

"${ECHO}" "${0} $(${DATE}): Setting up the SSL certificates and keys"
if [ ! -d ${HOME}/ssl/live/${WEBSITE_URL} ]
then
	"${MKDIR}" -p ${HOME}/ssl/live/${WEBSITE_URL}
fi

"${ECHO}" "${0} Configuring SSL certificate"
count="0"
while [ "${count}" -lt "5" ] && ( [ ! -f ${HOME}/ssl/live/${WEBSITE_URL}/fullchain.pem ] || [ ! -f ${HOME}/ssl/live/${WEBSITE_URL}/privkey.pem ] )
do
	"${get_from_datastore_script}" "ssl" "fullchain.pem" ${HOME}/ssl/live/${WEBSITE_URL}
	"${get_from_datastore_script}" "ssl" "privkey.pem" ${HOME}/ssl/live/${WEBSITE_URL}
	"${CHOWN}" -R www-data:www-data ${HOME}/ssl
	"${CHMOD}" 400 ${HOME}/ssl/live/${WEBSITE_URL}/fullchain.pem ${HOME}/ssl/live/${WEBSITE_URL}/privkey.pem
	count="$((count + 1))"
done

if [ "${count}" = "5" ]
then
	"${send_email_script}" "SSL CERFICICATES NOT SUCCESSFULLY INSTALLED" "The ssl certificates for a webserver have not been successfully installed" "ERROR"
fi

${HOME}/installation/InstallNginx.sh --flavor nginx --driver nala --app joomla --server-name "www.the-galley.uk" --ssl-cert /path/to/fullchain.pem --ssl-key /path/to/privkey.pem
#${HOME}/installation/InstallNginx.sh --flavor nginx --version 1.31.7 --app joomla
#./InstallNginx.sh --flavor nginx --driver nala --app wordpress
#./InstallNginx.sh --flavor nginx --driver nala --app drupal
#./InstallNginx.sh --flavor freenginx --version 1.31.7 --app moodle

#${HOME}/installation/InstallNginx.sh --flavor nginx --driver nala --branch mainline

# 2. Compile freenginx 1.31.7 with Brotli, Headers-More, TLS 1.3 & HTTP/3 QUIC
##./InstallNginx.sh --flavor freenginx --version 1.31.7 \
 # --server-name example.com \
 # --ssl-cert /etc/letsencrypt/live/https://example.com \
 # --ssl-key /etc/letsencrypt/live/https://example.com

# 3. Cleanly purge before switching flavors/drivers
#./PurgeNginx.sh
