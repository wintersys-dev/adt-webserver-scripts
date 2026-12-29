#!/bin/sh
#: Name:        InstallPHP.sh
#: Purpose:     Modular PHP pluggable installer orchestrator (nala + source)
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     2.1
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
JOURNALCTL="${JOURNALCTL:-$(command -v journalctl 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/journalctl')}"
NPROC="${NPROC:-$(command -v nproc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/nproc')}"
RUN_SERVICE_COMMAND="${RUN_SERVICE_COMMAND:-${HOME}/utilities/processing/RunServiceCommand.sh}"

DRIVER="nala"
PHP_VERSION=""
CORE_EXTENSIONS=""
EXTENSIONS=""
FPM_LISTEN=""
FPM_USER=""
FPM_GROUP=""
PHP_WORKER_MB=""
MANIFEST_FILE=""
CLI_ONLY=0
BUILD_ONLY=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
UNIT="/etc/systemd/system/php-fpm.service"
TMP="/var/tmp/php-install-$$"
ARCH=""

PHP_BIN="/usr/bin/php"
MAJOR_MINOR=""
PHP_PREFIX=""

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--driver nala|source] [--manifest FILE] [--version VERSION] [--extensions LIST] [--listen TARGET] [OPTIONS]
  --driver DRIVER         nala or source (default: nala)
  --manifest FILE         Path to PHP manifest file (default: ./manifests/default.manifest if present)
  --version VERSION       PHP version (e.g. 8.3 for nala, or 8.4.5 for source)
  --extensions LIST       Comma-separated PHP extensions (overrides manifest PHP_EXTENSIONS)
  --listen TARGET         Unix socket (/run/php/php-fpm.sock) or TCP addr:port (127.0.0.1:9000)
  --cli-only              Install PHP CLI only (skip php-fpm daemon)
  --build-only            Compile and stage binary release only (for upgrades)
  -h, --help              Show help
EOF
}

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

parse_manifest_defaults() {
	[ -n "${MANIFEST_FILE}" ] || return 0
	[ -r "${MANIFEST_FILE}" ] || die "Manifest file not readable: ${MANIFEST_FILE}"

	while IFS= read -r LINE || [ -n "${LINE}" ]; do
		case "${LINE}" in ""|\#*) continue ;; esac
		KEY="${LINE%%=*}"
		VAL="${LINE#*=}"
		case "${KEY}" in
			PHP_VERSION)           [ -z "${PHP_VERSION}" ] && PHP_VERSION="${VAL}" ;;
			PHP_CORE_EXTENSIONS)   [ -z "${CORE_EXTENSIONS}" ] && CORE_EXTENSIONS="${VAL}" ;;
			PHP_EXTENSIONS)        [ -z "${EXTENSIONS}" ] && EXTENSIONS="${VAL}" ;;
			PHP_LISTEN|PHP_SOCKET) [ -z "${FPM_LISTEN}" ] && FPM_LISTEN="${VAL}" ;;
			PHP_USER)              [ -z "${FPM_USER}" ] && FPM_USER="${VAL}" ;;
			PHP_GROUP)             [ -z "${FPM_GROUP}" ] && FPM_GROUP="${VAL}" ;;
			PHP_WORKER_MB)         [ -z "${PHP_WORKER_MB}" ] && PHP_WORKER_MB="${VAL}" ;;
		esac
	done < "${MANIFEST_FILE}"
}

validate_arguments() {
	CLI_VERSION=""
	CLI_EXTENSIONS=""
	CLI_LISTEN=""

	while [ "$#" -gt 0 ]; do
		case "$1" in
			--driver)          [ "$#" -ge 2 ] || die "Missing driver argument."; DRIVER="$2"; shift 2 ;;
			--manifest)        [ "$#" -ge 2 ] || die "Missing manifest argument."; MANIFEST_FILE="$2"; shift 2 ;;
			--version)         [ "$#" -ge 2 ] || die "Missing version argument."; CLI_VERSION="$2"; shift 2 ;;
			--extensions)      [ "$#" -ge 2 ] || die "Missing extensions argument."; CLI_EXTENSIONS="$2"; shift 2 ;;
			--listen|--socket) [ "$#" -ge 2 ] || die "Missing listen argument."; CLI_LISTEN="$2"; shift 2 ;;
			--cli-only)        CLI_ONLY=1; shift ;;
			--build-only)      BUILD_ONLY=1; shift ;;
			-h|--help)         usage; exit 0 ;;
			*)                 usage >&2; die "Unknown argument: $1" ;;
		esac
	done

	case "${DRIVER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid driver: ${DRIVER}" ;; esac

	if [ -z "${MANIFEST_FILE}" ] && [ -r "${SCRIPT_DIR}/manifests/default.manifest" ]; then
		MANIFEST_FILE="${SCRIPT_DIR}/manifests/default.manifest"
	fi

	parse_manifest_defaults

	[ -n "${CLI_VERSION}" ]    && PHP_VERSION="${CLI_VERSION}"
	[ -n "${CLI_EXTENSIONS}" ] && EXTENSIONS="${CLI_EXTENSIONS}"
	[ -n "${CLI_LISTEN}" ]     && FPM_LISTEN="${CLI_LISTEN}"

	[ -n "${PHP_VERSION}" ]     || die "--version (or PHP_VERSION in manifest) is required"
	[ -n "${CORE_EXTENSIONS}" ] || CORE_EXTENSIONS="cli,common,mysql,mbstring,curl,xml,zip,bcmath"
	[ -n "${FPM_LISTEN}" ]      || FPM_LISTEN="/run/php/php-fpm.sock"
	[ -n "${FPM_USER}" ]        || FPM_USER="www-data"
	[ -n "${FPM_GROUP}" ]       || FPM_GROUP="www-data"
	[ -n "${PHP_WORKER_MB}" ]   || PHP_WORKER_MB=64

	if [ "${PHP_VERSION}" = "auto" ]; then
		[ "${DRIVER}" = "nala" ] || die "--version auto is only supported with --driver nala"
		PHP_VERSION="$(apt-cache policy php-cli 2>/dev/null | "${AWK:-awk}" '/Candidate:/ {match($2, /[0-9]+\.[0-9]+/); if (RSTART) print substr($2, RSTART, RLENGTH); exit}')"
		[ -n "${PHP_VERSION}" ] || PHP_VERSION="8.4"
		log "Auto-selected native distro PHP branch: ${PHP_VERSION}"
	fi

	case "${PHP_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid PHP version: ${PHP_VERSION}" ;; esac
	MAJOR_MINOR="$("${PRINTF:-printf}" '%s' "${PHP_VERSION}" | "${CUT:-cut}" -d. -f1,2)"
	PHP_PREFIX="php${MAJOR_MINOR}"

	case "${FPM_LISTEN}" in
		/*) ;;
		*:*) ;;
		*[!0-9]*|"") die "Invalid listen target: ${FPM_LISTEN}" ;;
		*) FPM_LISTEN="127.0.0.1:${FPM_LISTEN}" ;;
	esac
}

check_environment() {
	[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
	ARCH="$("${UNAME}" -m)"
	case "${ARCH}" in x86_64|aarch64) ;; *) die "Unsupported architecture: ${ARCH}" ;; esac

	DRIVER_FILE="${DRIVER_DIR}/${DRIVER}.sh"
	[ -r "${DRIVER_FILE}" ] || die "Driver file not found: ${DRIVER_FILE}"
	. "${DRIVER_FILE}"
}

check_existing_installation() {
	log "Checking existing installations (php: ${PHP_PREFIX}, driver: ${DRIVER})"
	if [ "${BUILD_ONLY}" -eq 0 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"

		if [ -f "/etc/php/${MAJOR_MINOR}/cli/conf.d/99-manifest.ini" ]; then
			log "${PHP_PREFIX} is already configured — ensuring FPM is active and skipping installation."
			"${RUN_SERVICE_COMMAND}" "${PHP_PREFIX}-fpm" enable >/dev/null 2>&1 || true
			"${RUN_SERVICE_COMMAND}" "${PHP_PREFIX}-fpm" restart >/dev/null 2>&1 || true
			exit 0
		fi

		driver_check_existing
	fi
}

check_dependencies() {
	REQUIRED_PACKAGES="$("${GREP:-grep}" '^#: Requires:' "${DRIVER_FILE}" 2>/dev/null | "${SED:-sed}" -e 's/^#: Requires:[[:space:]]*//' | "${TR:-tr}" '\n' ' ' || true)"
	if [ -n "${REQUIRED_PACKAGES}" ]; then
		NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
		[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
		log "Installing prerequisites: ${REQUIRED_PACKAGES}"
		"${NALA_WRAPPER}" install -y ${REQUIRED_PACKAGES} || die "Prerequisite install failed"
	fi

	for CMD in "${GREP:-grep}" "${AWK:-awk}" "${SED:-sed}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}" "${LN:-ln}" "${RM:-rm}" "${WGET:-wget}" "${NPROC}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
	done

	if [ "${CLI_ONLY}" -eq 0 ]; then
		for CMD in "${SYSTEMCTL:-systemctl}" "${GETENT}" "${ID:-id}" "${GROUPADD}" "${USERADD}" "${JOURNALCTL}"
		do
			command -v "${CMD}" >/dev/null 2>&1 || die "Missing FPM dependency: ${CMD}"
		done
	fi

	driver_check_dependencies
}

prepare_environment() {
	"${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"

	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${GETENT}" group "${FPM_GROUP}" >/dev/null 2>&1 || "${GROUPADD}" --system "${FPM_GROUP}"
		"${ID:-id}" "${FPM_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${FPM_GROUP}" --home-dir /nonexistent --shell /usr/sbin/nologin "${FPM_USER}"
	fi
}

resolve_auto_sizing() {
	MANIFEST_INI="$1"
	MANIFEST_FPM="$2"

	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null || true)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024

	CPU_CORES="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
	[ -n "${CPU_CORES}" ] && [ "${CPU_CORES}" -gt 0 ] || CPU_CORES=1

	if [ -s "${MANIFEST_INI}" ] && "${GREP:-grep}" -qE '^opcache\.memory_consumption[[:space:]]*=[[:space:]]*auto$' "${MANIFEST_INI}"; then
		OPCACHE_MB=$((TOTAL_MB / 10))
		[ "${OPCACHE_MB}" -lt 64 ] && OPCACHE_MB=64
		[ "${OPCACHE_MB}" -gt 512 ] && OPCACHE_MB=512
		"${SED:-sed}" -i "s|^opcache\.memory_consumption[[:space:]]*=[[:space:]]*auto$|opcache.memory_consumption = ${OPCACHE_MB}|" "${MANIFEST_INI}"
	fi

	if [ -s "${MANIFEST_FPM}" ] && "${GREP:-grep}" -q '^pm\.max_children=auto$' "${MANIFEST_FPM}"; then
		RESERVE_MB=$((TOTAL_MB / 4))
		[ "${RESERVE_MB}" -lt 256 ] && RESERVE_MB=256

		AVAIL_MB=$((TOTAL_MB - RESERVE_MB))
		[ "${AVAIL_MB}" -lt 128 ] && AVAIL_MB=128

		RAM_MAX=$((AVAIL_MB / PHP_WORKER_MB))
		CPU_MAX=$((CPU_CORES * 16))

		MAX_CHILDREN="${RAM_MAX}"
		[ "${CPU_MAX}" -lt "${MAX_CHILDREN}" ] && MAX_CHILDREN="${CPU_MAX}"
		[ "${MAX_CHILDREN}" -lt 2 ] && MAX_CHILDREN=2

		MIN_SPARE=$((CPU_CORES))
		[ "${MIN_SPARE}" -lt 1 ] && MIN_SPARE=1
		[ "${MIN_SPARE}" -gt 4 ] && MIN_SPARE=4

		MAX_SPARE=$((CPU_CORES * 2))
		[ "${MAX_SPARE}" -lt 2 ] && MAX_SPARE=2
		[ "${MAX_SPARE}" -gt 8 ] && MAX_SPARE=8
		[ "${MAX_SPARE}" -gt "${MAX_CHILDREN}" ] && MAX_SPARE="${MAX_CHILDREN}"

		START_SERVERS=$(((MIN_SPARE + MAX_SPARE) / 2))
		[ "${START_SERVERS}" -lt 1 ] && START_SERVERS=1

		log "Auto-sized PHP-FPM (${TOTAL_MB}MB RAM, ${CPU_CORES} vCPU): max_children=${MAX_CHILDREN}, start=${START_SERVERS}, min_spare=${MIN_SPARE}, max_spare=${MAX_SPARE}"

		"${SED:-sed}" -i "s|^pm\.max_children=auto$|pm.max_children=${MAX_CHILDREN}|" "${MANIFEST_FPM}"
		"${GREP:-grep}" -q '^pm\.start_servers=' "${MANIFEST_FPM}"     || "${PRINTF:-printf}" 'pm.start_servers=%s\n' "${START_SERVERS}" >> "${MANIFEST_FPM}"
		"${GREP:-grep}" -q '^pm\.min_spare_servers=' "${MANIFEST_FPM}" || "${PRINTF:-printf}" 'pm.min_spare_servers=%s\n' "${MIN_SPARE}" >> "${MANIFEST_FPM}"
		"${GREP:-grep}" -q '^pm\.max_spare_servers=' "${MANIFEST_FPM}" || "${PRINTF:-printf}" 'pm.max_spare_servers=%s\n' "${MAX_SPARE}" >> "${MANIFEST_FPM}"
	fi
}


configure_software() {
	log "Configuring PHP and PHP-FPM"

	if [ "${CLI_ONLY}" -eq 0 ]; then
		POOL_CONF="/etc/php/${MAJOR_MINOR}/fpm/pool.d/www.conf"
		[ -f "${POOL_CONF}" ] || die "Missing FPM pool configuration: ${POOL_CONF}"

		"${SED:-sed}" -i "s|^[;[:space:]]*user[[:space:]]*=.*|user = ${FPM_USER}|" "${POOL_CONF}"
		"${SED:-sed}" -i "s|^[;[:space:]]*group[[:space:]]*=.*|group = ${FPM_GROUP}|" "${POOL_CONF}"
		"${SED:-sed}" -i "s|^[;[:space:]]*listen[[:space:]]*=.*|listen = ${FPM_LISTEN}|" "${POOL_CONF}"

		case "${FPM_LISTEN}" in
			/*)
				SOCK_DIR="$(dirname "${FPM_LISTEN}")"
				"${MKDIR:-mkdir}" -p "${SOCK_DIR}"
				"${CHOWN:-chown}" "${FPM_USER}:${FPM_GROUP}" "${SOCK_DIR}"
				"${SED:-sed}" -i "s|^[;[:space:]]*listen\.owner[[:space:]]*=.*|listen.owner = ${FPM_USER}|" "${POOL_CONF}"
				"${SED:-sed}" -i "s|^[;[:space:]]*listen\.group[[:space:]]*=.*|listen.group = ${FPM_GROUP}|" "${POOL_CONF}"
				"${SED:-sed}" -i "s|^[;[:space:]]*listen\.mode[[:space:]]*=.*|listen.mode = 0660|" "${POOL_CONF}"
				;;
			*)
				"${SED:-sed}" -i 's/^[[:space:]]*\(listen\.\(owner\|group\|mode\)[[:space:]]*=\)/;\1/' "${POOL_CONF}"
				;;
		esac
	fi

	[ -n "${MANIFEST_FILE}" ] || return 0

	MANIFEST_INI="${TMP}/99-manifest.ini"
	MANIFEST_FPM="${TMP}/manifest-fpm.kv"
	: > "${MANIFEST_INI}"
	: > "${MANIFEST_FPM}"

	while IFS= read -r LINE || [ -n "${LINE}" ]; do
		case "${LINE}" in
			""|\#*) continue ;;
			ini.*)
				KV="${LINE#ini.}"
				"${PRINTF:-printf}" '%s = %s\n' "${KV%%=*}" "${KV#*=}" >> "${MANIFEST_INI}"
				;;
			fpm.*)
				"${PRINTF:-printf}" '%s\n' "${LINE#fpm.}" >> "${MANIFEST_FPM}"
				;;
		esac
	done < "${MANIFEST_FILE}"

	resolve_auto_sizing "${MANIFEST_INI}" "${MANIFEST_FPM}"

	if [ -s "${MANIFEST_INI}" ]; then
		for SAPI in cli fpm; do
			TARGET_DIR="/etc/php/${MAJOR_MINOR}/${SAPI}/conf.d"
			if [ -d "${TARGET_DIR}" ]; then
				"${CP:-cp}" "${MANIFEST_INI}" "${TARGET_DIR}/99-manifest.ini"
				"${CHMOD:-chmod}" 644 "${TARGET_DIR}/99-manifest.ini"
			fi
		done
	fi

	if [ "${CLI_ONLY}" -eq 0 ] && [ -s "${MANIFEST_FPM}" ]; then
		SEP="$("${PRINTF:-printf}" '\001')"
		while IFS= read -r KV || [ -n "${KV}" ]; do
			K="${KV%%=*}"
			V="${KV#*=}"
			ESC_K="$("${PRINTF:-printf}" '%s' "${K}" | "${SED:-sed}" 's/[][\\.^$*]/\\&/g')"
			if "${GREP:-grep}" -qE "^[;[:space:]]*${ESC_K}[[:space:]]*=" "${POOL_CONF}"; then
				"${SED:-sed}" -i "s${SEP}^[;[:space:]]*${ESC_K}[[:space:]]*=.*${SEP}${K} = ${V}${SEP}" "${POOL_CONF}"
			else
				"${PRINTF:-printf}" '%s = %s\n' "${K}" "${V}" >> "${POOL_CONF}"
			fi
		done < "${MANIFEST_FPM}"
	fi
}



register_services() {
	[ "${CLI_ONLY}" -eq 0 ] || return 0
	if [ "${DRIVER}" = "nala" ]; then
		"${RUN_SERVICE_COMMAND}" "${PHP_PREFIX}-fpm" enable || die "Failed to enable ${PHP_PREFIX}-fpm service."
		driver_register_services
		"${SYSTEMCTL:-systemctl}" daemon-reload
	else
		driver_register_services
		"${SYSTEMCTL:-systemctl}" daemon-reload
		"${RUN_SERVICE_COMMAND}" php-fpm enable || die "Failed to enable php-fpm service."
	fi
}


activate_services() {
	[ "${CLI_ONLY}" -eq 0 ] || return 0
	log "Starting PHP-FPM service"
	if ! "${RUN_SERVICE_COMMAND}" php-fpm restart; then
		"${JOURNALCTL}" -u php-fpm.service -n 50 --no-pager >&2 || true
		die "PHP-FPM failed to start."
	fi
}

verify_installation() {
	log "Verifying PHP installation"
	"${PHP_BIN}" -v
	"${PHP_BIN}" -m

	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${RUN_SERVICE_COMMAND}" php-fpm is-active >/dev/null 2>&1 || die "php-fpm service is not active."
		case "${FPM_LISTEN}" in
			/*) [ -S "${FPM_LISTEN}" ] || die "PHP-FPM socket not found: ${FPM_LISTEN}" ;;
			*)
				TCP_PORT="${FPM_LISTEN##*:}"
				if command -v ss >/dev/null 2>&1; then
					ss -tln | "${GREP:-grep}" -qE ":${TCP_PORT}[[:space:]]" || die "PHP-FPM not listening on ${FPM_LISTEN}"
				fi
				;;
		esac
		"${PRINTF:-printf}" "PHP (%s/%s) ready on %s\n" "${DRIVER}" "${PHP_PREFIX}" "${FPM_LISTEN}"
	else
		"${PRINTF:-printf}" "PHP CLI (%s/%s) ready.\n" "${DRIVER}" "${PHP_PREFIX}"
	fi
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_existing_installation; check_dependencies
prepare_environment; driver_acquire_software; driver_install_software
[ "${BUILD_ONLY}" -eq 1 ] && exit 0
configure_software; register_services; activate_services; verify_installation


