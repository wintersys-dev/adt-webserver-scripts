#!/bin/sh
#: Name:        AuditInstalledSoftware.sh
#: Purpose:     Audits installed binaries, vhost configs & services on the live system
#:              and writes accurate marker files into ${HOME}/runtime/installedsoftware/.
#: Author:      Peter Winter
#: Date:        30/12/2026
#: Version:     1.0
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

# Firewalls
command -v ufw >/dev/null 2>&1             && mark "InstallUFW.sh"
command -v iptables >/dev/null 2>&1        && mark "InstallIPTables.sh"

# Datastore & FUSE tooling
command -v s5cmd >/dev/null 2>&1           && mark "InstallS5CMD.sh"
command -v s3cmd >/dev/null 2>&1           && mark "InstallS3CMD.sh"
command -v rclone >/dev/null 2>&1          && mark "InstallRclone.sh"
command -v fusermount3 >/dev/null 2>&1     && mark "InstallFuse3.sh"
command -v geesefs >/dev/null 2>&1         && mark "InstallGeeseFS.sh"

# Security & intrusion prevention
command -v fail2ban-client >/dev/null 2>&1 && mark "InstallFail2Ban.sh"

# Application language & libraries
if command -v php >/dev/null 2>&1
then
	mark "InstallApplicationLanguage.sh"
	mark "InstallApplicationLanguageLibraries.sh"
fi

# Webservers (marked only when binary AND active site configuration exist)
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

# Databases
if command -v mariadbd >/dev/null 2>&1 || command -v mysqld >/dev/null 2>&1
then
	mark "InstallMariaDB.sh"
fi
if command -v postgres >/dev/null 2>&1
then
	mark "InstallPostgres.sh"
fi

