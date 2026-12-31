#!/bin/sh
#: Name:        InstallApache.sh
#: Purpose:     Modular Apache HTTP Server binary installer (nala + source).
#:              Exits cleanly (0) if Apache is already installed so ConfigureApache.sh can always follow.
#:              Selects role-specific module manifests (e.g. reverseproxy.manifest, authenticator.manifest)
#:              automatically when --app is passed for source builds.
#: Author:      Peter Winter
#: Date:        31/12/2026
#: Version:     3.1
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

UNAME="${UNAME:-$(command -v uname 2>/dev/null || "${PRINTF:-printf}" '/bin/uname')}"
GETENT="${GETENT:-$(command -v getent 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/getent')}"
GROUPADD="${GROUPADD:-$(command -v groupadd 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/groupadd')}"
USERADD="${USERADD:-$(command -v useradd 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/useradd')}"

DRIVER="nala"
APACHE_VERSION=""
APR_VERSION="1.7.5"
APR_UTIL_VERSION="1.6.3"
APACHE_USER="www-data"
APACHE_APP="default"
BUILD_ONLY=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
MANIFEST_DIR="${MANIFEST_DIR:-${SCRIPT_DIR}/manifests}"
APACHE_MODULES_MANIFEST="${APACHE_MODULES_MANIFEST:-${MANIFEST_DIR}/modules.manifest}"
TMP="/var/tmp/apache-install-$$"
ARCH=""
APACHE_BIN="/usr/sbin/apache2"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--driver)           DRIVER="$2"; shift 2 ;;
		--version)          APACHE_VERSION="$2"; shift 2 ;;
		--apr-version)      APR_VERSION="$2"; shift 2 ;;
		--apr-util-version) APR_UTIL_VERSION="$2"; shift 2 ;;
		--user)             APACHE_USER="$2"; shift 2 ;;
		--app)              APACHE_APP="$2"; shift 2 ;;
		--build-only)       BUILD_ONLY=1; shift 1 ;;
		*)                  shift 1 ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
case "${DRIVER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid driver: ${DRIVER}" ;; esac
ARCH="$("${UNAME}" -m)"
case "${ARCH}" in x86_64|aarch64) ;; *) die "Unsupported architecture: ${ARCH}" ;; esac

if [ -r "${MANIFEST_DIR}/${APACHE_APP}.manifest" ]; then
	APACHE_MODULES_MANIFEST="${MANIFEST_DIR}/${APACHE_APP}.manifest"
fi

DRIVER_FILE="${DRIVER_DIR}/${DRIVER}.sh"
[ -r "${DRIVER_FILE}" ] || die "Driver file not found: ${DRIVER_FILE}"
. "${DRIVER_FILE}"

log "Checking existing Apache installation (driver: ${DRIVER}, app: ${APACHE_APP})"
if [ "${BUILD_ONLY}" -eq 0 ] && [ -x "${APACHE_BIN}" ]; then
	log "Apache is already installed at ${APACHE_BIN} — skipping installation."
	exit 0
fi

driver_check_existing

REQUIRED_PACKAGES="$("${GREP:-grep}" '^#: Requires:' "${DRIVER_FILE}" 2>/dev/null | "${SED:-sed}" -e 's/^#: Requires:[[:space:]]*//' | "${TR:-tr}" '\n' ' ' || true)"
if [ -n "${REQUIRED_PACKAGES}" ]; then
	NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
	log "Installing prerequisites: ${REQUIRED_PACKAGES}"
	"${NALA_WRAPPER}" install -y ${REQUIRED_PACKAGES} || die "Prerequisite install failed"
fi

driver_check_dependencies

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"
"${GETENT}" group "${APACHE_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${APACHE_USER}"
"${ID:-id}" "${APACHE_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${APACHE_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${APACHE_USER}"

driver_acquire_software
driver_install_software
log "Apache binary installation complete."

