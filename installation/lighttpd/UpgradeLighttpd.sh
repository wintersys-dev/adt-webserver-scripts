#!/bin/sh
#: Name:        UpgradeLighttpd.sh
#: Purpose:     Graceful binary upgrade & rollback using InstallLighttpd.sh --build-only
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.0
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

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

TARGET_VERSION=""
BASE="/opt/lighttpd"
CONFIG_FILE="/etc/lighttpd/lighttpd.conf"
LIGHTTPD_BIN="/usr/sbin/lighttpd"
INSTALL_LIGHTTPD="${INSTALL_LIGHTTPD:-${HOME}/installation/lighttpd/InstallLighttpd.sh}"
RUN_SERVICE_COMMAND="${RUN_SERVICE_COMMAND:-${HOME}/utilities/processing/RunServiceCommand.sh}"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--version) [ "$#" -ge 2 ] || die "Missing version"; TARGET_VERSION="$2"; shift 2 ;;
		*) die "Unknown argument: $1" ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -n "${TARGET_VERSION}" ] || die "--version is required."
case "${TARGET_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${TARGET_VERSION}" ;; esac

NEW_RELEASE="${BASE}/releases/lighttpd-${TARGET_VERSION}"
CURRENT_LINK="${BASE}/current"

PREV_TARGET=""
if [ -L "${CURRENT_LINK}" ]; then
	PREV_TARGET="$(readlink -f "${CURRENT_LINK}")"
fi

if [ ! -x "${NEW_RELEASE}/sbin/lighttpd" ]; then
	[ -x "${INSTALL_LIGHTTPD}" ] || die "Missing installer: ${INSTALL_LIGHTTPD}"
	log "Building Lighttpd ${TARGET_VERSION} via InstallLighttpd.sh --build-only"
	"${INSTALL_LIGHTTPD}" --driver source --version "${TARGET_VERSION}" --build-only
fi

[ -x "${NEW_RELEASE}/sbin/lighttpd" ] || die "Target binary not found: ${NEW_RELEASE}/sbin/lighttpd"

rollback() {
	log "Rolling back Lighttpd to previous binary..."
	if [ -n "${PREV_TARGET}" ] && [ -d "${PREV_TARGET}" ]; then
		"${LN:-ln}" -sfn "${PREV_TARGET}" "${CURRENT_LINK}"
		"${LN:-ln}" -sfn "${CURRENT_LINK}/sbin/lighttpd" "${LIGHTTPD_BIN}"
		"${RUN_SERVICE_COMMAND}" lighttpd restart >/dev/null 2>&1 || true
	fi
	die "Lighttpd upgrade failed and was rolled back."
}

log "Testing configuration syntax against new Lighttpd ${TARGET_VERSION} binary"
if ! "${NEW_RELEASE}/sbin/lighttpd" -tt -f "${CONFIG_FILE}"; then
	rollback
fi

log "Switching ${CURRENT_LINK} -> ${NEW_RELEASE}"
"${LN:-ln}" -sfn "${NEW_RELEASE}" "${CURRENT_LINK}"
"${LN:-ln}" -sfn "${CURRENT_LINK}/sbin/lighttpd" "${LIGHTTPD_BIN}"

log "Reloading Lighttpd service"
if ! "${RUN_SERVICE_COMMAND}" lighttpd reload 2>/dev/null; then
	"${RUN_SERVICE_COMMAND}" lighttpd restart || rollback
fi

sleep 1
"${RUN_SERVICE_COMMAND}" lighttpd is-active >/dev/null 2>&1 || rollback

"${LIGHTTPD_BIN}" -v
"${PRINTF:-printf}" "Upgrade to Lighttpd %s complete.\n" "${TARGET_VERSION}"

