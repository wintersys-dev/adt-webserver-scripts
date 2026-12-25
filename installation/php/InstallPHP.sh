#!/bin/sh
#: Name:        InstallPHP.sh
#: Purpose:     PHP Nala Installer + Sury/Ondrej Repo, Manifest & Dynamic Sizing
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.3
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

PHP_VERSION=""
CORE_EXTENSIONS=""
EXTENSIONS=""
FPM_LISTEN=""
FPM_USER=""
FPM_GROUP=""
INSTALL_COMPOSER=""
PHP_WORKER_MB=""
MANIFEST_FILE=""
CLI_ONLY=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
RUN_SERVICE_COMMAND="${RUN_SERVICE_COMMAND:-${HOME}/utilities/processing/RunServiceCommand.sh}"

UNIT="/etc/systemd/system/php-fpm.service"
TMP="/var/tmp/php-install-$$"

PHP_BIN="/usr/bin/php"
MAJOR_MINOR=""
PHP_PREFIX=""

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--manifest FILE] [--version VERSION] [--extensions LIST] [--listen TARGET] [OPTIONS]
  --manifest FILE         Path to PHP manifest file (default: ./manifests/default.manifest if present)
  --version VERSION       PHP version, e.g. 8.3 or 8.4 (overrides manifest PHP_VERSION)
  --extensions LIST       Comma-separated PHP extensions (overrides manifest PHP_EXTENSIONS)
  --listen TARGET         Unix socket (/run/php/php-fpm.sock) or TCP addr:port (127.0.0.1:9000)
  --cli-only              Install PHP CLI only (skip php-fpm daemon)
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
			PHP_INSTALL_COMPOSER)  [ -z "${INSTALL_COMPOSER}" ] && INSTALL_COMPOSER="${VAL}" ;;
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
			--manifest)        [ "$#" -ge 2 ] || die "Missing manifest argument."; MANIFEST_FILE="$2"; shift 2 ;;
			--version)         [ "$#" -ge 2 ] || die "Missing version argument."; CLI_VERSION="$2"; shift 2 ;;
			--extensions)      [ "$#" -ge 2 ] || die "Missing extensions argument."; CLI_EXTENSIONS="$2"; shift 2 ;;
			--listen|--socket) [ "$#" -ge 2 ] || die "Missing listen argument."; CLI_LISTEN="$2"; shift 2 ;;
			--cli-only)        CLI_ONLY=1; shift ;;
			-h|--help)         usage; exit 0 ;;
			*)                 usage >&2; die "Unknown argument: $1" ;;
		esac
	done

	if [ -z "${MANIFEST_FILE}" ] && [ -r "${SCRIPT_DIR}/manifests/default.manifest" ]; then
		MANIFEST_FILE="${SCRIPT_DIR}/manifests/default.manifest"
	fi

	parse_manifest_defaults

	[ -n "${CLI_VERSION}" ]    && PHP_VERSION="${CLI_VERSION}"
	[ -n "${CLI_EXTENSIONS}" ] && EXTENSIONS="${CLI_EXTENSIONS}"
	[ -n "${CLI_LISTEN}" ]     && FPM_LISTEN="${CLI_LISTEN}"

	[ -n "${PHP_VERSION}" ]      || die "--version (or PHP_VERSION in manifest) is required"
	[ -n "${CORE_EXTENSIONS}" ]  || CORE_EXTENSIONS="cli,common,mysql,mbstring,curl,xml,zip,bcmath"
	[ -n "${FPM_LISTEN}" ]       || FPM_LISTEN="/run/php/php-fpm.sock"
	[ -n "${FPM_USER}" ]         || FPM_USER="www-data"
	[ -n "${FPM_GROUP}" ]        || FPM_GROUP="www-data"
	[ -n "${INSTALL_COMPOSER}" ] || INSTALL_COMPOSER=0
	[ -n "${PHP_WORKER_MB}" ]    || PHP_WORKER_MB=64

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
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"

	REQUIRED_CMDS="grep awk find mkdir chown chmod ln sed dpkg-query apt-cache wget"
	if [ "${CLI_ONLY}" -eq 0 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"
		REQUIRED_CMDS="${REQUIRED_CMDS} systemctl getent id groupadd useradd journalctl"
	fi

	for CMD in ${REQUIRED_CMDS}; do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
	done

	if dpkg-query -W -f='${db:Status-Abbrev}' "${PHP_PREFIX}-cli" 2>/dev/null | "${GREP:-grep}" -q '^ii'; then
		die "${PHP_PREFIX}-cli is already installed"
	fi
}

prepare_environment() {
	"${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"

	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${GETENT:-getent}" group "${FPM_GROUP}" >/dev/null 2>&1 || "${GROUPADD:-groupadd}" --system "${FPM_GROUP}"
		"${ID:-id}" "${FPM_USER}" >/dev/null 2>&1 || "${USERADD:-useradd}" --system --gid "${FPM_GROUP}" --home-dir /nonexistent --shell /usr/sbin/nologin "${FPM_USER}"
	fi
}

ensure_php_repository() {
	if apt-cache show "${PHP_PREFIX}-cli" >/dev/null 2>&1; then
		log "${PHP_PREFIX} is already available in configured repositories"
		return 0
	fi

	[ -r /etc/os-release ] || die "Cannot detect OS: /etc/os-release missing"
	OS_ID="$("${AWK:-awk}" -F= '/^ID=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
	OS_CODENAME="$("${AWK:-awk}" -F= '/^VERSION_CODENAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
	[ -n "${OS_CODENAME}" ] || die "Could not determine VERSION_CODENAME from /etc/os-release"

	case "${OS_ID}" in
		debian)
			SOURCES_TPL="${TEMPLATE_DIR}/php.sources.tpl"
			[ -r "${SOURCES_TPL}" ] || die "Missing Sury repository template: ${SOURCES_TPL}"
			log "Adding Ondrej Sury PHP repository for Debian (${OS_CODENAME})"
			"${NALA_WRAPPER}" install --no-install-recommends -y ca-certificates apt-transport-https
			"${MKDIR:-mkdir}" -p /usr/share/keyrings
			SURY_HOST="packages.sury.org"
			SURY_PATH="/php"
			"${WGET:-wget}" -qO /usr/share/keyrings/deb.sury.org-php.gpg "https://${SURY_HOST}${SURY_PATH}/apt.gpg" \
				|| die "Failed to download Sury GPG key"
			"${CHMOD:-chmod}" 644 /usr/share/keyrings/deb.sury.org-php.gpg

			"${SED:-sed}" \
				-e "s|__SURY_HOST__|${SURY_HOST}|g" \
				-e "s|__SURY_PATH__|${SURY_PATH}|g" \
				-e "s|__OS_CODENAME__|${OS_CODENAME}|g" \
				"${SOURCES_TPL}" > /etc/apt/sources.list.d/php.sources
			"${CHMOD:-chmod}" 644 /etc/apt/sources.list.d/php.sources
			;;
		ubuntu)
			log "Adding ppa:ondrej/php repository for Ubuntu (${OS_CODENAME})"
			command -v add-apt-repository >/dev/null 2>&1 \
				|| "${NALA_WRAPPER}" install --no-install-recommends -y software-properties-common
			LC_ALL=C.UTF-8 add-apt-repository -y ppa:ondrej/php </dev/null \
				|| die "Failed to add ppa:ondrej/php"
			;;
		*)
			die "Unsupported OS for automatic PHP repository setup: ${OS_ID}"
			;;
	esac

	"${NALA_WRAPPER}" update
	apt-cache show "${PHP_PREFIX}-cli" >/dev/null 2>&1 \
		|| die "${PHP_PREFIX}-cli still not found after adding PHP repository"
}

install_packages() {
	log "Installing ${PHP_PREFIX} core and extensions via nala"
	PKGS=""
	ALL_EXTS="${CORE_EXTENSIONS},${EXTENSIONS}"
	[ "${CLI_ONLY}" -eq 0 ] && ALL_EXTS="${ALL_EXTS},fpm"

	OLD_IFS="${IFS}"
	IFS=','
	for EXT in ${ALL_EXTS}; do
		EXT="$("${PRINTF:-printf}" '%s' "${EXT}" | "${SED:-sed}" 's/^[[:space:]]*//;s/[[:space:]]*$//')"
		[ -n "${EXT}" ] || continue
		case " ${PKGS} " in
			*" ${PHP_PREFIX}-${EXT} "*) ;;
			*) PKGS="${PKGS} ${PHP_PREFIX}-${EXT}" ;;
		esac
	done
	IFS="${OLD_IFS}"

	"${NALA_WRAPPER}" install --no-install-recommends -y ${PKGS}

	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${LN:-ln}" -sf "/usr/sbin/${PHP_PREFIX}-fpm" /usr/sbin/php-fpm
	fi

	if [ "${INSTALL_COMPOSER}" = "1" ] && ! command -v composer >/dev/null 2>&1; then
		log "Installing Composer"
		"${WGET:-wget}" -qO "${TMP}/composer-setup.php" "https://getcomposer.org" \
			|| die "Failed to download Composer installer"
		"${PHP_BIN}" "${TMP}/composer-setup.php" --install-dir=/usr/local/bin --filename=composer --quiet \
			|| die "Composer installation failed"
	fi
}

resolve_auto_sizing() {
	MANIFEST_INI="$1"
	MANIFEST_FPM="$2"

	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024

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

		MAX_CHILDREN=$((AVAIL_MB / PHP_WORKER_MB))
		[ "${MAX_CHILDREN}" -lt 2 ] && MAX_CHILDREN=2

		START_SERVERS=$((MAX_CHILDREN / 4))
		[ "${START_SERVERS}" -lt 1 ] && START_SERVERS=1

		MIN_SPARE=$((MAX_CHILDREN / 6))
		[ "${MIN_SPARE}" -lt 1 ] && MIN_SPARE=1

		MAX_SPARE=$((MAX_CHILDREN / 2))
		[ "${MAX_SPARE}" -lt "${START_SERVERS}" ] && MAX_SPARE="${START_SERVERS}"

		log "Auto-sized PHP-FPM pool for ${TOTAL_MB}MB RAM: max_children=${MAX_CHILDREN}, start=${START_SERVERS}, min_spare=${MIN_SPARE}, max_spare=${MAX_SPARE}"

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

		"${SED:-sed}" -i "s|^user = .*|user = ${FPM_USER}|" "${POOL_CONF}"
		"${SED:-sed}" -i "s|^group = .*|group = ${FPM_GROUP}|" "${POOL_CONF}"
		"${SED:-sed}" -i "s|^listen = .*|listen = ${FPM_LISTEN}|" "${POOL_CONF}"

		case "${FPM_LISTEN}" in
			/*)
				SOCK_DIR="$(dirname "${FPM_LISTEN}")"
				"${MKDIR:-mkdir}" -p "${SOCK_DIR}"
				"${CHOWN:-chown}" "${FPM_USER}:${FPM_GROUP}" "${SOCK_DIR}"
				"${SED:-sed}" -i "s|^listen\.owner = .*|listen.owner = ${FPM_USER}|" "${POOL_CONF}"
				"${SED:-sed}" -i "s|^listen\.group = .*|listen.group = ${FPM_GROUP}|" "${POOL_CONF}"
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
		while IFS= read -r KV || [ -n "${KV}" ]; do
			K="${KV%%=*}"
			V="${KV#*=}"
			if "${GREP:-grep}" -qE "^[;[:space:]]*${K}[[:space:]]*=" "${POOL_CONF}"; then
				"${SED:-sed}" -i "s|^[;[:space:]]*${K}[[:space:]]*=.*|${K} = ${V}|" "${POOL_CONF}"
			else
				"${PRINTF:-printf}" '%s = %s\n' "${K}" "${V}" >> "${POOL_CONF}"
			fi
		done < "${MANIFEST_FPM}"
	fi
}

activate_services() {
	[ "${CLI_ONLY}" -eq 0 ] || return 0

	log "Enabling and starting ${PHP_PREFIX}-fpm"
	"${RUN_SERVICE_COMMAND}" "${PHP_PREFIX}-fpm" enable || die "Failed to enable ${PHP_PREFIX}-fpm"
	"${LN:-ln}" -sf "/lib/systemd/system/${PHP_PREFIX}-fpm.service" "${UNIT}"
	"${SYSTEMCTL:-systemctl}" daemon-reload

	if ! "${RUN_SERVICE_COMMAND}" "${PHP_PREFIX}-fpm" restart; then
		"${JOURNALCTL:-journalctl}" -u "${PHP_PREFIX}-fpm.service" -n 50 --no-pager >&2
		die "PHP-FPM failed to start."
	fi
}

verify_installation() {
	log "Verifying PHP installation"
	"${PHP_BIN}" -v
	"${PHP_BIN}" -m

	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${RUN_SERVICE_COMMAND}" "${PHP_PREFIX}-fpm" is-active >/dev/null 2>&1 || die "${PHP_PREFIX}-fpm is not active."
		case "${FPM_LISTEN}" in
			/*) [ -S "${FPM_LISTEN}" ] || die "PHP-FPM socket not found: ${FPM_LISTEN}" ;;
			*)
				TCP_PORT="${FPM_LISTEN##*:}"
				if command -v ss >/dev/null 2>&1; then
					ss -tln | "${GREP:-grep}" -qE ":${TCP_PORT}[[:space:]]" || die "PHP-FPM not listening on ${FPM_LISTEN}"
				fi
				;;
		esac
		"${PRINTF:-printf}" "PHP (%s) ready on %s\n" "${PHP_PREFIX}" "${FPM_LISTEN}"
	else
		"${PRINTF:-printf}" "PHP CLI (%s) ready.\n" "${PHP_PREFIX}"
	fi
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; prepare_environment; ensure_php_repository
install_packages; configure_software; activate_services; verify_installation
