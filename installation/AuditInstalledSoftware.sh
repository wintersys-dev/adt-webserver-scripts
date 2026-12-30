#!/bin/sh
#: Name:        AuditInstalledSoftware.sh
#: Purpose:     Audits installed binaries, vhost configs & tooling on the live system
#:              and writes accurate marker files into ${HOME}/runtime/installedsoftware/.
#: Author:      Peter Winter
#: Date:        30/12/2026
#: Version:     1.1
set -eu

if [ -r /home/homedir.dat ]
then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]
then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

MARKER_DIR="${HOME}/runtime/installedsoftware"
"${MKDIR:-mkdir}" -p "${MARKER_DIR}"

mark() {
	"${TOUCH:-touch}" "${MARKER_DIR}/$1"
}

HOST_NAME="$("${HOSTNAME:-hostname}")"

# Firewall
command -v ufw >/dev/null 2>&1         && mark "InstallUFW.sh"

# FUSE & Object Storage Mounts (note: InstallFuse3.sh creates InstallFuse.sh marker)
(command -v fusermount3 >/dev/null 2>&1 || command -v fusermount >/dev/null 2>&1) && mark "InstallFuse.sh"
command -v geesefs >/dev/null 2>&1     && mark "InstallGeeseFS.sh"
command -v goofys >/dev/null 2>&1      && mark "InstallGoofyFS.sh"

# Application Language & PHP Tooling
command -v php >/dev/null 2>&1         && mark "InstallApplicationLanguage.sh"
command -v composer >/dev/null 2>&1    && mark "InstallComposer.sh"
command -v drush >/dev/null 2>&1       && mark "InstallDrush.sh"
command -v wp >/dev/null 2>&1          && mark "InstallWPCLI.sh"

# Webserver (marked only when binary AND active site configuration exist)
if [ -x /usr/sbin/apache2 ] && [ -f /etc/apache2/sites-enabled/000-default.conf ]
then
	mark "InstallWebserver.sh"
elif [ -x /usr/sbin/nginx ] && [ -f /etc/nginx/sites-enabled/default.conf ]
then
	mark "InstallWebserver.sh"
elif [ -x /usr/sbin/lighttpd ] && [ -f /etc/lighttpd/conf-enabled/50-app-routes.conf ]
then
	mark "InstallWebserver.sh"
fi

# Role-Specific Services (Reverse Proxy & Authenticator)
case "${HOST_NAME}" in
	rp-*)
		if [ -x /usr/sbin/nginx ] || [ -x /usr/sbin/haproxy ] || [ -x /usr/bin/caddy ]
		then
			mark "InstallReverseProxy.sh"
		fi
		;;
	*-auth-*)
		if [ -x /usr/sbin/nginx ] || [ -x /usr/sbin/apache2 ] || [ -x /usr/sbin/lighttpd ]
		then
			mark "InstallAuthenticator.sh"
		fi
		;;
esac


