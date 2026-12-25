#!/bin/sh
#: Name:        UpgradeNginx.sh
#: Purpose:     Zero-downtime binary upgrade & rollback using InstallNginx.sh --build-only
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     2.0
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

NGINX_FLAVOUR="nginx"
TARGET_VERSION=""
PID_FILE="/run/nginx.pid"
OLD_PID_FILE="${PID_FILE}.oldbin"
NGINX_BIN="/usr/sbin/nginx"
INSTALL_NGINX="${INSTALL_NGINX:-${HOME}/installation/nginx/InstallNginx.sh}"

if "${NGINX_BIN}" -v 2>&1 | "${GREP:-grep}" -qi "freenginx"; then
	NGINX_FLAVOUR="freenginx"
else
	NGINX_FLAVOUR="nginx"
fi

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--flavour) [ "$#" -ge 2 ] || die "Missing flavour"; NGINX_FLAVOUR="$2"; shift 2 ;;
		--version) [ "$#" -ge 2 ] || die "Missing version"; TARGET_VERSION="$2"; shift 2 ;;
		-h|--help)
			"${PRINTF:-printf}" "Usage: %s [--flavour nginx|freenginx] --version VERSION\n" "$0"
			exit 0 ;;
		*) die "Unknown argument: $1" ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
case "${NGINX_FLAVOUR}" in
	nginx|freenginx) BASE="/opt/nginx" ;;
	*)               die "Unsupported flavour: ${NGINX_FLAVOUR}" ;;
esac

[ -n "${TARGET_VERSION}" ] || die "--version is required."
NEW_RELEASE="${BASE}/releases/${NGINX_FLAVOUR}-${TARGET_VERSION}"
CURRENT_LINK="${BASE}/current"

# Record currently active release before building so rollback always restores it
PREV_TARGET=""
if [ -L "${CURRENT_LINK}" ]; then
	PREV_TARGET="$(readlink -f "${CURRENT_LINK}")"
fi

# Delegate compilation to InstallNginx.sh --build-only if release does not exist yet
if [ ! -x "${NEW_RELEASE}/sbin/nginx" ]; then
	[ -x "${INSTALL_NGINX}" ] || die "Missing installer: ${INSTALL_NGINX}"
	log "Building ${NGINX_FLAVOUR} ${TARGET_VERSION} via InstallNginx.sh --build-only"
	"${INSTALL_NGINX}" --flavour "${NGINX_FLAVOUR}" --driver source --version "${TARGET_VERSION}" --build-only
fi

[ -x "${NEW_RELEASE}/sbin/nginx" ] || die "Target binary not found: ${NEW_RELEASE}/sbin/nginx"
[ -s "${PID_FILE}" ] || die "Running master PID file not found: ${PID_FILE}"

OLD_PID="$("${CAT:-cat}" "${PID_FILE}")"
kill -0 "${OLD_PID}" 2>/dev/null || die "Master PID ${OLD_PID} is not running."

rollback() {
	log "Rolling back to previous binary..."
	if [ -n "${PREV_TARGET}" ] && [ -d "${PREV_TARGET}" ]; then
		"${LN:-ln}" -sfn "${PREV_TARGET}" "${CURRENT_LINK}"
		"${LN:-ln}" -sfn "${CURRENT_LINK}/sbin/nginx" "${NGINX_BIN}"
	fi
	if [ -s "${OLD_PID_FILE}" ]; then
		kill -HUP "${OLD_PID}" 2>/dev/null || true
		NEW_PID="$("${CAT:-cat}" "${PID_FILE}" 2>/dev/null || true)"
		[ -n "${NEW_PID}" ] && [ "${NEW_PID}" != "${OLD_PID}" ] && kill -TERM "${NEW_PID}" 2>/dev/null || true
	fi
	die "Zero-downtime upgrade failed and was rolled back."
}

log "Testing configuration syntax against new ${NGINX_FLAVOUR} ${TARGET_VERSION} binary"
if ! "${NEW_RELEASE}/sbin/nginx" -t; then
	rollback
fi

log "Switching ${CURRENT_LINK} -> ${NEW_RELEASE}"
"${LN:-ln}" -sfn "${NEW_RELEASE}" "${CURRENT_LINK}"
"${LN:-ln}" -sfn "${CURRENT_LINK}/sbin/nginx" "${NGINX_BIN}"

log "Sending USR2 to master PID ${OLD_PID} to spawn new master"
kill -USR2 "${OLD_PID}" || rollback

COUNT=0
while [ "${COUNT}" -lt 20 ] && { [ ! -s "${OLD_PID_FILE}" ] || [ ! -s "${PID_FILE}" ]; }; do
	sleep 1
	COUNT=$((COUNT + 1))
done

[ -s "${OLD_PID_FILE}" ] && [ -s "${PID_FILE}" ] || rollback

NEW_PID="$("${CAT:-cat}" "${PID_FILE}")"
[ "${NEW_PID}" != "${OLD_PID}" ] || rollback
kill -0 "${NEW_PID}" 2>/dev/null || rollback

log "New master running (PID ${NEW_PID}); sending WINCH to drain old workers (PID ${OLD_PID})"
kill -WINCH "${OLD_PID}" || rollback
sleep 2

log "Sending QUIT to retire old master (PID ${OLD_PID})"
kill -QUIT "${OLD_PID}" || rollback

sleep 1
"${NGINX_BIN}" -v
"${PRINTF:-printf}" "Zero-downtime upgrade to %s %s complete (active PID: %s)\n" "${NGINX_FLAVOUR}" "${TARGET_VERSION}" "${NEW_PID}"


