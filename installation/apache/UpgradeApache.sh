#!/bin/sh
#: Name:        UpgradeApache.sh
#: Purpose:     Zero-downtime binary upgrade & rollback using InstallApache.sh --build-only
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
BASE="/opt/apache"
PID_FILE="/var/run/apache2/apache2.pid"
APACHE_BIN="/usr/sbin/apache2"
APACHECTL_BIN="/usr/sbin/apache2ctl"
INSTALL_APACHE="${INSTALL_APACHE:-${HOME}/installation/apache/InstallApache.sh}"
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

NEW_RELEASE="${BASE}/releases/apache-${TARGET_VERSION}"
CURRENT_LINK="${BASE}/current"

PREV_TARGET=""
if [ -L "${CURRENT_LINK}" ]; then
	PREV_TARGET="$(readlink -f "${CURRENT_LINK}")"
fi

if [ ! -x "${NEW_RELEASE}/bin/httpd" ]; then
	[ -x "${INSTALL_APACHE}" ] || die "Missing installer: ${INSTALL_APACHE}"
	log "Building Apache ${TARGET_VERSION} via InstallApache.sh --build-only"
	"${INSTALL_APACHE}" --driver source --version "${TARGET_VERSION}" --build-only
fi

[ -x "${NEW_RELEASE}/bin/httpd" ] || die "Target binary not found: ${NEW_RELEASE}/bin/httpd"
[ -s "${PID_FILE}" ] || die "Running Apache PID file not found: ${PID_FILE}"

OLD_PID="$("${CAT:-cat}" "${PID_FILE}")"
kill -0 "${OLD_PID}" 2>/dev/null || die "Apache master PID ${OLD_PID} is not running."

rollback() {
	log "Rolling back Apache to previous binary..."
	if [ -n "${PREV_TARGET}" ] && [ -d "${PREV_TARGET}" ]; then
		"${LN:-ln}" -sfn "${PREV_TARGET}" "${CURRENT_LINK}"
		"${LN:-ln}" -sfn "${CURRENT_LINK}/bin/httpd" "${APACHE_BIN}"
		"${LN:-ln}" -sfn "${CURRENT_LINK}/bin/apachectl" "${APACHECTL_BIN}"
		"${APACHECTL_BIN}" -k graceful >/dev/null 2>&1 || "${RUN_SERVICE_COMMAND}" apache2 restart >/dev/null 2>&1 || true
	fi
	die "Apache upgrade failed and was rolled back."
}

log "Switching ${CURRENT_LINK} -> ${NEW_RELEASE}"
"${LN:-ln}" -sfn "${NEW_RELEASE}" "${CURRENT_LINK}"
"${LN:-ln}" -sfn "${CURRENT_LINK}/bin/httpd" "${APACHE_BIN}"
"${LN:-ln}" -sfn "${CURRENT_LINK}/bin/apachectl" "${APACHECTL_BIN}"

log "Testing configuration syntax against Apache ${TARGET_VERSION}"
if ! "${APACHECTL_BIN}" -t; then
	rollback
fi

log "Triggering graceful Apache reload (zero dropped connections)"
if ! "${APACHECTL_BIN}" -k graceful; then
	rollback
fi

sleep 2
"${RUN_SERVICE_COMMAND}" apache2 is-active >/dev/null 2>&1 || rollback

"${APACHE_BIN}" -v
"${PRINTF:-printf}" "Graceful upgrade to Apache %s complete.\n" "${TARGET_VERSION}"

