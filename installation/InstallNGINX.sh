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
