#!/bin/sh
#: Name:        AuditInstalledSoftware.sh
#: Purpose:     Audits installed binaries/services on the live system and generates
#:              accurate marker files in ${HOME}/runtime/installedsoftware/.
#: Author:      Peter Winter
#: Date:        30/12/2026
#: Version:     1.0
set -eu

HOME="$(cat /home/homedir.dat)"
MARKER_DIR="${HOME}/runtime/installedsoftware"
mkdir -p "${MARKER_DIR}"

mark() { touch "${MARKER_DIR}/$1"; }

# Core tools
command -v ufw >/dev/null 2>&1          && mark "InstallUFW.sh"
command -v iptables >/dev/null 2>&1     && mark "InstallIPTables.sh"
command -v s5cmd >/dev/null 2>&1        && mark "InstallS5CMD.sh"
command -v s3cmd >/dev/null 2>&1        && mark "InstallS3CMD.sh"
command -v rclone >/dev/null 2>&1       && mark "InstallRclone.sh"
command -v fusermount3 >/dev/null 2>&1  && mark "InstallFuse3.sh"
command -v geesefs >/dev/null 2>&1      && mark "InstallGeeseFS.sh"
command -v fail2ban-client >/dev/null 2>&1 && mark "InstallFail2Ban.sh"

# Application language & libraries
if command -v php >/dev/null 2>&1; then
	mark "InstallApplicationLanguage.sh"
	mark "InstallApplicationLanguageLibraries.sh"
fi

# Webservers (only mark when both binary AND active vhost config exist)
if [ -x /usr/sbin/apache2 ] && [ -f /etc/apache2/sites-enabled/000-default.conf ]; then
	mark "InstallWebserver.sh"
elif [ -x /usr/sbin/nginx ] && [ -f /etc/nginx/sites-enabled/default.conf ]; then
	mark "InstallWebserver.sh"
elif [ -x /usr/sbin/lighttpd ] && [ -f /etc/lighttpd/conf-enabled/50-app-routes.conf ]; then
	mark "InstallWebserver.sh"
fi

# Databases
(command -v mariadbd >/dev/null 2>&1 || command -v mysqld >/dev/null 2>&1) && mark "InstallMariaDB.sh"
command -v postgres >/dev/null 2>&1 && mark "InstallPostgres.sh"
