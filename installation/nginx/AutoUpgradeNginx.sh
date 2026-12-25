#!/bin/sh
#: Name:        AutoUpgradeNginx.sh
#: Purpose:     Checks upstream NGINX / freenginx releases, performs zero-downtime
#:              upgrades via UpgradeNginx.sh, and prunes old compiled releases.
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.1
#:
#: Usage:       AutoUpgradeNginx.sh [--flavour nginx|freenginx] [--branch mainline|stable] [--keep N]
#:
#: Example Cron Entries (stagger across multi-webserver nodes):
#:   15 3 * * * /root/installation/nginx/AutoUpgradeNginx.sh --flavour nginx --branch mainline --keep 3 >/var/log/nginx-autoupgrade.log 2>&1
#:   30 3 * * * /root/installation/nginx/AutoUpgradeNginx.sh --flavour nginx --branch stable --keep 3 >/var/log/nginx-autoupgrade.log 2>&1
#:   45 3 * * * /root/installation/nginx/AutoUpgradeNginx.sh --flavour freenginx --branch mainline --keep 3 >/var/log/nginx-autoupgrade.log 2>&1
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

NGINX_FLAVOUR="nginx"
NGINX_BRANCH="mainline"
KEEP_RELEASES=3
NGINX_BIN="/usr/sbin/nginx"
RELEASES_DIR="/opt/nginx/releases"
CURRENT_LINK="/opt/nginx/current"
UPGRADE_SCRIPT="${UPGRADE_SCRIPT:-${HOME}/installation/nginx/UpgradeNginx.sh}"
SEND_EMAIL="${SEND_EMAIL:-${HOME}/services/email/SendEmail.sh}"
LOCK_FILE="/run/lock/nginx-auto-upgrade.lock"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--flavour) [ "$#" -ge 2 ] || die "Missing flavour"; NGINX_FLAVOUR="$2"; shift 2 ;;
		--branch)  [ "$#" -ge 2 ] || die "Missing branch"; NGINX_BRANCH="$2"; shift 2 ;;
		--keep)    [ "$#" -ge 2 ] || die "Missing keep count"; KEEP_RELEASES="$2"; shift 2 ;;
		*) die "Unknown argument: $1" ;;
	esac
done

case "${NGINX_FLAVOUR}" in nginx|freenginx) ;; *) die "Unsupported flavour: ${NGINX_FLAVOUR}" ;; esac
case "${NGINX_BRANCH}" in mainline|stable) ;; *) die "Unsupported branch: ${NGINX_BRANCH}" ;; esac
case "${KEEP_RELEASES}" in ""|*[!0-9]*|0) die "Invalid --keep value: ${KEEP_RELEASES} (must be >= 1)" ;; esac

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -x "${NGINX_BIN}" ] || die "Missing binary: ${NGINX_BIN}"
[ -x "${UPGRADE_SCRIPT}" ] || die "Missing upgrade script: ${UPGRADE_SCRIPT}"

# Prevent overlapping cron runs
"${MKDIR:-mkdir}" -p /run/lock
exec 9>"${LOCK_FILE}"
"${FLOCK:-flock}" -n 9 || exit 0

prune_old_releases() {
	[ -d "${RELEASES_DIR}" ] || return 0
	ACTIVE_TARGET=""
	[ -L "${CURRENT_LINK}" ] && ACTIVE_TARGET="$(readlink -f "${CURRENT_LINK}")"

	# Sort matching flavour release directories newest-first by mtime and remove anything past KEEP_RELEASES
	IDX=0
	for REL in $("${LS:-ls}" -1dt "${RELEASES_DIR}/${NGINX_FLAVOUR}-"* 2>/dev/null || true)
	do
		[ -d "${REL}" ] || continue
		IDX=$(( IDX + 1 ))
		[ "${IDX}" -le "${KEEP_RELEASES}" ] && continue
		[ "${REL}" = "${ACTIVE_TARGET}" ] && continue
		"${PRINTF:-printf}" "Pruning old release: %s\n" "${REL}"
		"${RM:-rm}" -rf "${REL}"
	done
}

# Detect currently running version
CURRENT_RAW="$("${NGINX_BIN}" -v 2>&1)"
CURRENT_VER="$("${PRINTF:-printf}" '%s' "${CURRENT_RAW}" | "${SED:-sed}" -n 's|.*/\([0-9][0-9.]*\).*|\1|p')"
[ -n "${CURRENT_VER}" ] || die "Unable to detect current version from: ${CURRENT_RAW}"

PROTO="https://"
if [ "${NGINX_FLAVOUR}" = "freenginx" ]; then
	DL_URL="${PROTO}freenginx.org/en/download.html"
	PKG_PREFIX="freenginx"
else
	DL_URL="${PROTO}nginx.org/en/download.html"
	PKG_PREFIX="nginx"
fi

HTML="$("${WGET:-wget}" -q -O - "${DL_URL}")" || die "Failed to fetch ${DL_URL}"

if [ "${NGINX_BRANCH}" = "stable" ]; then
	LATEST_VER="$("${PRINTF:-printf}" '%s' "${HTML}" | "${AWK:-awk}" -v p="${PKG_PREFIX}" '
		/Stable version/ { in_sec=1; next }
		in_sec && match($0, p "-[0-9]+\\.[0-9]+\\.[0-9]+\\.tar\\.gz") {
			s = substr($0, RSTART + length(p) + 1, RLENGTH - length(p) - 8)
			print s; exit
		}
	')"
else
	LATEST_VER="$("${PRINTF:-printf}" '%s' "${HTML}" | "${AWK:-awk}" -v p="${PKG_PREFIX}" '
		/Mainline version/ { in_sec=1; next }
		in_sec && match($0, p "-[0-9]+\\.[0-9]+\\.[0-9]+\\.tar\\.gz") {
			s = substr($0, RSTART + length(p) + 1, RLENGTH - length(p) - 8)
			print s; exit
		}
	')"
fi

[ -n "${LATEST_VER}" ] || die "Could not parse latest ${NGINX_BRANCH} version from ${DL_URL}"

if [ "${CURRENT_VER}" = "${LATEST_VER}" ]; then
	"${PRINTF:-printf}" "%s is already at latest %s version (%s).\n" "${NGINX_FLAVOUR}" "${NGINX_BRANCH}" "${CURRENT_VER}"
	prune_old_releases
	exit 0
fi

"${PRINTF:-printf}" "Upgrading %s (%s): %s -> %s\n" "${NGINX_FLAVOUR}" "${NGINX_BRANCH}" "${CURRENT_VER}" "${LATEST_VER}"
if "${UPGRADE_SCRIPT}" --flavour "${NGINX_FLAVOUR}" --version "${LATEST_VER}"; then
	prune_old_releases
	[ -x "${SEND_EMAIL}" ] && "${SEND_EMAIL}" "NGINX AUTO-UPGRADE SUCCEEDED" "${NGINX_FLAVOUR} upgraded cleanly from ${CURRENT_VER} to ${LATEST_VER}" "INFO" || true
else
	[ -x "${SEND_EMAIL}" ] && "${SEND_EMAIL}" "NGINX AUTO-UPGRADE FAILED" "${NGINX_FLAVOUR} upgrade from ${CURRENT_VER} to ${LATEST_VER} failed and was rolled back" "ERROR" || true
	exit 1
fi
