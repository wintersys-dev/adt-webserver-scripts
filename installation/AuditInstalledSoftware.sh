#!/bin/sh
#: Name:        AuditInstalledSoftware.sh
#: Purpose:     Audits installed binaries, vhost configs & tooling on the live system
#:              and writes accurate marker files into ${HOME}/runtime/installedsoftware/.
#: Author:      Peter Winter
#: Date:        31/12/2026
#: Version:     1.3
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

MARKER_DIR="${HOME}/runtime/installedsoftware"
"${MKDIR:-mkdir}" -p "${MARKER_DIR}"

mark() {
	"${TOUCH:-touch}" "${MARKER_DIR}/$1"
}

check_bin() {
	BIN_NAME="$1"
	MARKER_NAME="$2"
	if command -v "${BIN_NAME}" >/dev/null 2>&1; then
		mark "${MARKER_NAME}"
	fi
}

has_active_webserver() {
	if [ -x /usr/sbin/apache2 ] && [ -n "$("${FIND:-find}" /etc/apache2/sites-enabled -maxdepth 1 \( -type f -o -type l \) -name '*.conf' 2>/dev/null || true)" ]; then
		return 0
	elif [ -x /usr/sbin/nginx ] && [ -n "$("${FIND:-find}" /etc/nginx/conf.d /etc/nginx/sites-enabled -maxdepth 1 \( -type f -o -type l \) -name 'default.conf' 2>/dev/null || true)" ]; then
		return 0
	elif [ -x /usr/sbin/lighttpd ] && [ -n "$("${FIND:-find}" /etc/lighttpd/conf-enabled -maxdepth 1 \( -type f -o -type l \) -name '*.conf' 2>/dev/null || true)" ]; then
		return 0
	fi
	return 1
}

HOST_NAME="$("${HOSTNAME:-hostname}")"

# Firewall
check_bin ufw "InstallUFW.sh"
check_bin iptables "InstallIPTables.sh"

# FUSE & Object Storage Mounts
if command -v fusermount3 >/dev/null 2>&1 || command -v fusermount >/dev/null 2>&1; then
	mark "InstallFuse.sh"
fi
check_bin geesefs "InstallGeeseFS.sh"
check_bin goofys "InstallGoofyFS.sh"

# Application Language & PHP Tooling
check_bin php "InstallApplicationLanguage.sh"
check_bin composer "InstallComposer.sh"
check_bin drush "InstallDrush.sh"
check_bin wp "InstallWPCLI.sh"

# Role-Specific Web / Proxy / Authenticator Services
case "${HOST_NAME}" in
	*-rp-*)
		if has_active_webserver; then mark "InstallReverseProxy.sh"; fi
		;;
	*-auth-*)
		if has_active_webserver; then mark "InstallAuthenticator.sh"; fi
		;;
	*)
		if has_active_webserver; then mark "InstallWebserver.sh"; fi
		;;
esac


exit 0



