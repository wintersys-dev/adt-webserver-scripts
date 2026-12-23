#!/bin/sh
#: Name:        UpgradeNginx.sh
#: Purpose:     Zero-downtime binary upgrade for /opt/nginx & /opt/freenginx builds
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.0
set -eu

if [ -r /home/homedir.dat ]; then
        HOME="$("${CAT:-cat}" /home/homedir.dat)"
        [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

NGINX_FLAVOR="nginx"
TARGET_VERSION=""
PID_FILE="/run/nginx.pid"
OLD_PID_FILE="${PID_FILE}.oldbin"
NGINX_BIN="/usr/sbin/nginx"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
        case "$1" in
                --flavor)  [ "$#" -ge 2 ] || die "Missing flavor"; NGINX_FLAVOR="$2"; shift 2 ;;
                --version) [ "$#" -ge 2 ] || die "Missing version"; TARGET_VERSION="$2"; shift 2 ;;
                -h|--help)
                        echo "Usage: $0 --flavor nginx|freenginx --version VERSION"
                        exit 0 ;;
                *) die "Unknown argument: $1" ;;
        esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
case "${NGINX_FLAVOR}" in
        nginx)     BASE="/opt/nginx" ;;
        freenginx) BASE="/opt/freenginx" ;;
        *)         die "Unsupported flavor: ${NGINX_FLAVOR}" ;;
esac

[ -n "${TARGET_VERSION}" ] || die "--version is required."
NEW_RELEASE="${BASE}/releases/${NGINX_FLAVOR}-${TARGET_VERSION}"
CURRENT_LINK="${BASE}/current"

[ -x "${NEW_RELEASE}/sbin/nginx" ] || die "Target binary not found: ${NEW_RELEASE}/sbin/nginx"
[ -s "${PID_FILE}" ] || die "Running master PID file not found: ${PID_FILE}"

OLD_PID="$("${CAT:-cat}" "${PID_FILE}")"
kill -0 "${OLD_PID}" 2>/dev/null || die "Master PID ${OLD_PID} is not running."

PREV_TARGET=""
if [ -L "${CURRENT_LINK}" ]; then
        PREV_TARGET="$(readlink -f "${CURRENT_LINK}")"
fi

log "Testing configuration syntax against new ${NGINX_FLAVOR} ${TARGET_VERSION} binary"
"${NEW_RELEASE}/sbin/nginx" -t || die "New binary failed configuration syntax check."

log "Switching ${CURRENT_LINK} -> ${NEW_RELEASE}"
"${LN:-ln}" -sfn "${NEW_RELEASE}" "${CURRENT_LINK}"
"${LN:-ln}" -sf "${CURRENT_LINK}/sbin/nginx" "${NGINX_BIN}"
