#!/bin/sh
#: Name:        PurgeNginx.sh
#: Purpose:     Purge existing NGINX & freenginx installations
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.1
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

log "Stopping NGINX services"
systemctl stop nginx.service 2>/dev/null || true
systemctl disable nginx.service 2>/dev/null || true

log "Discovering installed NGINX packages"
PACKAGES=$(dpkg-query -W -f='${db:Status-Abbrev} ${binary:Package}\n' 2>/dev/null | awk '$1 ~ /^ii/ { p=$2; sub(/:.*/,"",p); if (p ~ /^nginx/ || p ~ /^libnginx-/) print $2 }' | sort -u)

if [ -n "$PACKAGES" ]; then
        log "Purging NGINX packages"
        # shellcheck disable=SC2086
        DEBIAN_FRONTEND=noninteractive apt-get -o DPkg::Lock::Timeout=120 purge -y $PACKAGES || die "APT purge failed."
else
        log "No matching NGINX packages installed"
fi

log "Removing systemd units, repo configs, and binaries"
rm -rf /etc/systemd/system/nginx.service /etc/systemd/system/nginx.service.d \
       /etc/systemd/system/multi-user.target.wants/nginx.service \
       /etc/apt/sources.list.d/nginx.list /etc/apt/preferences.d/99nginx \
       /usr/share/keyrings/nginx-archive-keyring.gpg /opt/nginx /opt/freenginx

systemctl daemon-reload
systemctl reset-failed || true

if [ -L /usr/sbin/nginx ]; then
        TARGET=$(readlink -f /usr/sbin/nginx 2>/dev/null || true)
        case "$TARGET" in /opt/nginx/*|/opt/freenginx/*) rm -f /usr/sbin/nginx ;; esac
fi

log "Removing configuration, cache, and logs"
rm -rf /etc/nginx /var/log/nginx /var/cache/nginx /run/nginx.pid /run/nginx.lock

if [ "$REMOVE_DATA" -eq 1 ]; then
        log "Removing webroot (/var/www/html)"
        rm -rf /var/www/html
fi

systemctl is-active nginx.service 2>/dev/null && die "NGINX is still running." || true
log "NGINX purge completed successfully"
