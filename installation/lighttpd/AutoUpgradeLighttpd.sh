#!/bin/sh
#: Name:        AutoUpgradeLighttpd.sh
#: Purpose:     Checks upstream Lighttpd releases, performs graceful upgrades
#:              via UpgradeLighttpd.sh, and prunes old compiled releases.
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.0
#:
#: Usage:       AutoUpgradeLighttpd.sh [--keep N]
#:
#: Example Cron Entries (stagger across multi-webserver nodes):
#:   15 3 * * * /root/installation/lighttpd/AutoUpgradeLighttpd.sh --keep 3 >/var/log/lighttpd-autoupgrade.log 2>&1
#:   30 3 * * * /root/installation/lighttpd/AutoUpgradeLighttpd.sh --keep 3 >/var/log/lighttpd-autoupgrade.log 2>&1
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

KEEP_RELEASES=3
LIGHTTPD_BIN="/usr/sbin/lighttpd"
RELEASES_DIR="/opt/lighttpd/releases"
CURRENT_LINK="/opt/lighttpd/current"
UPGRADE_SCRIPT="${UPGRADE_SCRIPT:-${HOME}/installation/lighttpd/UpgradeLighttpd.sh}"
SEND_EMAIL="${SEND_EMAIL:-${HOME}/services/email/SendEmail.sh}"
LOCK_FILE="/run/lock/lighttpd-auto-upgrade.lock"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--keep) [ "$#" -ge 2 ] || die "Missing keep count"; KEEP_RELEASES="$2"; shift 2 ;;
		*) die "Unknown argument: $1" ;;
	esac
done

case "${KEEP_RELEASES}" in ""|*[!0-9]*|0) die "Invalid --keep value: ${KEEP_RELEASES} (must be >= 1)" ;; esac

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -x "${LIGHTTPD_BIN}" ] || die "Missing binary: ${LIGHTTPD_BIN}"
[ -x "${UPGRADE_SCRIPT}" ] || die "Missing upgrade script: ${UPGRADE_SCRIPT}"

"${MKDIR:-mkdir}" -p /run/lock
exec 9>"${LOCK_FILE}"
"${FLOCK:-flock}" -n 9 || exit 0

prune_old_releases() {
	[ -d "${RELEASES_DIR}" ] || return 0
	ACTIVE_TARGET=""
	[ -L "${CURRENT_LINK}" ] && ACTIVE_TARGET="$(readlink -f "${CURRENT_LINK}")"

	IDX=0
	for REL in $("${LS:-ls}" -1dt "${RELEASES_DIR}/lighttpd-"* 2>/dev/null || true)
	do
		[ -d "${REL}" ] || continue
		IDX=$(( IDX + 1 ))
		[ "${IDX}" -le "${KEEP_RELEASES}" ] && continue
		[ "${REL}" = "${ACTIVE_TARGET}" ] && continue
		"${PRINTF:-printf}" "Pruning old release: %s\n" "${REL}"
		"${RM:-rm}" -rf "${REL}"
	done
}

CURRENT_RAW="$("${LIGHTTPD_BIN}" -v 2>&1)"
CURRENT_VER="$("${PRINTF:-printf}" '%s' "${CURRENT_RAW}" | "${SED:-sed}" -n 's|.*lighttpd/\([0-9][0-9.]*\).*|\1|p')"
[ -n "${CURRENT_VER}" ] || die "Unable to detect current Lighttpd version from: ${CURRENT_RAW}"

PROTO="https://"
SUB="download"
DOM="lighttpd"
TLD="net"
SERIES="$("${PRINTF:-printf}" '%s' "${CURRENT_VER}" | "${AWK:-awk}" -F'.' '{print $1"."$2}')"
DL_URL="${PROTO}${SUB}.${DOM}.${TLD}/lighttpd/releases-${SERIES}.x/"

HTML="$("${WGET:-wget}" -q -O - "${DL_URL}")" || die "Failed to fetch ${DL_URL}"
LATEST_VER="$("${PRINTF:-printf}" '%s' "${HTML}" | "${SED:-sed}" -n 's/.*lighttpd-\([0-9][0-9.]*\)\.tar\.xz.*/\1/p' | sort -V | "${TAIL:-tail}" -n 1)"
[ -n "${LATEST_VER}" ] || die "Could not parse latest Lighttpd version from ${DL_URL}"

if [ "${CURRENT_VER}" = "${LATEST_VER}" ]; then
	"${PRINTF:-printf}" "Lighttpd is already at latest version (%s).\n" "${CURRENT_VER}"
	prune_old_releases
	exit 0
fi

"${PRINTF:-printf}" "Upgrading Lighttpd: %s -> %s\n" "${CURRENT_VER}" "${LATEST_VER}"
if "${UPGRADE_SCRIPT}" --version "${LATEST_VER}"; then
	prune_old_releases
	[ -x "${SEND_EMAIL}" ] && "${SEND_EMAIL}" "LIGHTTPD AUTO-UPGRADE SUCCEEDED" "Lighttpd upgraded cleanly from ${CURRENT_VER} to ${LATEST_VER}" "INFO" || true
else
	[ -x "${SEND_EMAIL}" ] && "${SEND_EMAIL}" "LIGHTTPD AUTO-UPGRADE FAILED" "Lighttpd upgrade from ${CURRENT_VER} to ${LATEST_VER} failed and was rolled back" "ERROR" || true
	exit 1
fi

