#!/bin/sh
#: Name:        PurgeApache.sh
#: Purpose:     Purge existing Apache installations (APT & /opt/apache builds)
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.0
set -eu

if [ -r /home/homedir.dat ]; then
	HOME="$(cat /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

REMOVE_DATA=0
log() { echo ""; echo "==> $*"; }
die() { echo "ERROR: $*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
        case "$1" in
                --remove-data) REMOVE_DATA=1; shift ;;
                -h|--help)     echo "Usage: $0 [--remove-data]"; exit 0 ;;
                *)             die "Unknown argument: $1" ;;
        esac
done

[ "$(id -u)" -eq 0 ] || die "Run as root."
for CMD in dpkg-query systemctl apt-get; do
        command -v "$CMD" >/dev/null 2>&1 || die "$CMD is required."
done

log "Stopping Apache services"
systemctl stop apache2.service 2>/dev/null || true
systemctl disable apache2.service 2>/dev/null || true

log "Discovering installed Apache packages"
PACKAGES=$(dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package}\n' 2>/dev/null | awk '$1 ~ /^ii/ { p=$2; sub(/:.*/,"",p); if (p ~ /^apache2/ || p ~ /^libapache2-/) print $2 }' | sort -u)

if [ -n "$PACKAGES" ]; then
        log "Purging Apache packages"
        # shellcheck disable=SC2086
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 purge -y $PACKAGES || die "APT purge failed."
fi

log "Removing systemd units, custom binaries, and logs"
rm -rf /etc/systemd/system/apache2.service /etc/systemd/system/apache2.service.d \
       /etc/systemd/system/multi-user.target.wants/apache2.service \
       /opt/apache /etc/apache2 /var/log/apache2 /run/apache2

systemctl daemon-reload
systemctl reset-failed || true

for BIN in /usr/sbin/apache2 /usr/sbin/apache2ctl; do
        if [ -L "$BIN" ]; then
                TARGET=$(readlink -f "$BIN" 2>/dev/null || true)
                case "$TARGET" in /opt/apache/*) rm -f "$BIN" ;; esac
        fi
done

if [ "$REMOVE_DATA" -eq 1 ]; then
        log "Removing webroot (/var/www/html)"
        rm -rf /var/www/html
fi

systemctl is-active apache2.service 2>/dev/null && die "Apache is still running." || true
log "Apache purge completed successfully"
