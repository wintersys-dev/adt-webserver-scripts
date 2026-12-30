#!/bin/sh
#: Name:        PurgePHP.sh
#: Purpose:     Completely removes PHP (both nala/apt packages and source-compiled builds),
#:              stops php-fpm units, removes /etc/php & sockets, and clears ADT PHP markers.
#: Author:      Peter Winter
#: Date:        30/12/2026
#: Version:     1.0
#:
#: Usage:       PurgePHP.sh [-y|--yes] [-h|--help]
set -eu
umask 022

if [ -r /home/homedir.dat ]; then
        HOME="$("${CAT:-cat}" /home/homedir.dat)"
        [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]; then
        HOME="$("${CAT:-cat}" /home/buildhome.dat)"
        [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
        HOME="/root"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
        "${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
        exit 0
fi

RUN_SERVICE_COMMAND="${RUN_SERVICE_COMMAND:-${HOME}/utilities/processing/RunServiceCommand.sh}"
NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"

FORCE=0
while [ "$#" -gt 0 ]; do
        case "$1" in
                -y|--yes) FORCE=1; shift ;;
                *)        "${PRINTF:-printf}" "ERROR: Unknown argument: %s\n" "$1" >&2; exit 1 ;;
        esac
done

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."

if [ "${FORCE}" -eq 0 ]; then
        "${PRINTF:-printf}" "WARNING: This will completely purge PHP, PHP-FPM, and /etc/php configurations. Continue? [y/N]: "
        read -r CONFIRM
        case "${CONFIRM}" in y|Y|yes|YES) ;; *) "${PRINTF:-printf}" "Aborted.\n"; exit 0 ;; esac
fi

log "1. Stopping and disabling PHP-FPM services"
for UNIT_PATH in /lib/systemd/system/php*-fpm.service /usr/lib/systemd/system/php*-fpm.service /etc/systemd/system/php*-fpm.service; do
        [ -e "${UNIT_PATH}" ] || continue
        SVC_NAME="$(basename "${UNIT_PATH}" .service)"
        if [ -x "${RUN_SERVICE_COMMAND}" ]; then
                "${RUN_SERVICE_COMMAND}" "${SVC_NAME}" stop >/dev/null 2>&1 || true
                "${RUN_SERVICE_COMMAND}" "${SVC_NAME}" disable >/dev/null 2>&1 || true
        else
                "${SYSTEMCTL:-systemctl}" stop "${SVC_NAME}" >/dev/null 2>&1 || true
                "${SYSTEMCTL:-systemctl}" disable "${SVC_NAME}" >/dev/null 2>&1 || true
        fi
done

log "2. Purging distro PHP packages (nala / apt-get)"
if command -v dpkg-query >/dev/null 2>&1; then
        PHP_PKGS="$(dpkg-query -W -f='${Package}\n' 'php*' 'libapache2-mod-php*' 2>/dev/null || true)"
        if [ -n "${PHP_PKGS}" ]; then
                if [ -x "${NALA_WRAPPER}" ]; then
                        # shellcheck disable=SC2086
                        "${NALA_WRAPPER}" purge -y ${PHP_PKGS} || true
                        "${NALA_WRAPPER}" autoremove -y || true
                else
                        # shellcheck disable=SC2086
                        DEBIAN_FRONTEND=noninteractive apt-get purge -y ${PHP_PKGS} || true
                        DEBIAN_FRONTEND=noninteractive apt-get autoremove -y || true
                fi
        fi
fi

log "3. Removing source-compiled PHP binaries, units & directories"
for BIN in /usr/local/bin/php /usr/local/bin/php-cgi /usr/local/bin/php-config /usr/local/bin/phpize /usr/local/sbin/php-fpm; do
        [ -e "${BIN}" ] || [ -L "${BIN}" ] && "${RM:-rm}" -f "${BIN}"
done

for SRC_DIR in /opt/php /usr/local/php /usr/local/etc/php /usr/local/lib/php /usr/local/include/php; do
        [ -d "${SRC_DIR}" ] && "${RM:-rm}" -rf "${SRC_DIR}"
done

"${RM:-rm}" -f /etc/systemd/system/php*-fpm.service
"${SYSTEMCTL:-systemctl}" daemon-reload >/dev/null 2>&1 || true

log "4. Cleaning /etc/php, sockets, logs & ADT marker files"
"${RM:-rm}" -rf /etc/php /run/php /var/log/php*
"${RM:-rm}" -f "${HOME}/runtime/installedsoftware/InstallApplicationLanguage.sh" \
               "${HOME}/runtime/installedsoftware/InstallApplicationLanguageLibraries.sh"

log "PHP purge complete."
