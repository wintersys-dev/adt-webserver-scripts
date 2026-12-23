#!/bin/sh
#: Name:        PurgeLighttpd.sh
#: Purpose:     Purge existing Lighttpd installations (APT & /opt/lighttpd builds)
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

log "Stopping Lighttpd services"
systemctl stop lighttpd.service 2>/dev/null || true
systemctl disable lighttpd.service 2>/dev/null || true

log "Discovering installed Lighttpd packages"
PACKAGES=$(dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package}\n' 2>/dev/null | awk '$1 ~ /^ii/ { p=$2; sub(/:.*/,"",p); if (p ~ /^lighttpd/) print $2 }' | sort -u)

if [ -n "$PACKAGES" ]; then
        log "Purging Lighttpd packages"
        # shellcheck disable=SC2086
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 purge -y $PACKAGES || die "APT purge failed."
fi

log "Removing systemd units, custom binaries, and logs"
rm -rf /etc/systemd/system/lighttpd.service /etc/systemd/system/lighttpd.service.d \
       /etc/systemd/system/multi-user.target.wants/lighttpd.service \
       /opt/lighttpd /etc/lighttpd /var/log/lighttpd /var/cache/lighttpd /run/lighttpd.pid

systemctl daemon-reload
systemctl reset-failed || true

if [ -L /usr/sbin/lighttpd ]; then
        TARGET=$(readlink -f /usr/sbin/lighttpd 2>/dev/null || true)
        case "$TARGET" in /opt/lighttpd/*) rm -f /usr/sbin/lighttpd ;; esac
fi

if [ "$REMOVE_DATA" -eq 1 ]; then
        log "Removing webroot (/var/www/html)"
        rm -rf /var/www/html
fi

systemctl is-active lighttpd.service 2>/dev/null && die "Lighttpd is still running." || true
log "Lighttpd purge completed successfully"
