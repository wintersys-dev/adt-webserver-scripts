#!/bin/sh
#: Name:        InstallLighttpd.sh
#: Purpose:     Modular Lighttpd pluggable installer orchestrator (nala + source)
#: Author:      Peter Winter
#: Date:        26/12/2026
#: Version:     2.3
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
OPENSSL="${OPENSSL:-$(command -v openssl 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/openssl')}"
RUN_SERVICE_COMMAND="${RUN_SERVICE_COMMAND:-${HOME}/utilities/processing/RunServiceCommand.sh}"

DRIVER="nala"
WEBROOT="/var/www/html"
LIGHTTPD_APP="joomla"
PHP_SOCKET=""
PHP_FASTCGI_TARGET=""
LIGHTTPD_VERSION=""
LIGHTTPD_PORT=80
BIND_ADDRESS="0.0.0.0"
LIGHTTPD_USER="www-data"
SERVER_NAME="_"
SSL_CERT=""
SSL_KEY=""
BUILD_ONLY=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
MANIFEST_DIR="${MANIFEST_DIR:-${SCRIPT_DIR}/manifests}"
APP_DIR="${APP_DIR:-${SCRIPT_DIR}/apps}"
LIGHTTPD_MODULES_MANIFEST="${LIGHTTPD_MODULES_MANIFEST:-${MANIFEST_DIR}/modules.manifest}"
UNIT="/etc/systemd/system/lighttpd.service"
TMP="/var/tmp/lighttpd-install-$$"
ARCH=""

LIGHTTPD_BIN="/usr/sbin/lighttpd"
CONFIGDIR="/etc/lighttpd"
LOGDIR="/var/log/lighttpd"

LIGHTTPD_MAX_CONNECTIONS=1024
LIGHTTPD_MAX_FDS=2048
LIGHTTPD_MAX_WORKERS=0

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--driver nala|source] [OPTIONS]
  --driver DRIVER         nala or source (default: nala)
  --webroot PATH          Default: /var/www/html
  --app APP               Application routing profile: joomla, wordpress, drupal, moodle, static (default: joomla)
  --php-socket TARGET     PHP-FPM socket (/run/php/php-fpm.sock) or TCP addr:port (127.0.0.1:9000)
  --php-listen TARGET     Alias for --php-socket
  --version VERSION       Required for source driver (e.g. 1.4.82)
  --port PORT             HTTP port (default: 80)
  --bind-address IP       Bind address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      ServerName value (default: _)
  --ssl-cert PATH         SSL certificate path (enables HTTPS)
  --ssl-key PATH          SSL private key path
  --build-only            Compile and stage binary release only (for upgrades)
  -h, --help              Show help
EOF
}

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

validate_arguments() {
	while [ "$#" -gt 0 ]
	do
		case "$1" in
			--driver)                  [ "$#" -ge 2 ] || die "Missing driver"; DRIVER="$2"; shift 2 ;;
			--webroot)                 [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
			--app)                     [ "$#" -ge 2 ] || die "Missing app"; LIGHTTPD_APP="$2"; shift 2 ;;
			--php-socket|--php-listen) [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
			--version)                 [ "$#" -ge 2 ] || die "Missing version"; LIGHTTPD_VERSION="$2"; shift 2 ;;
			--port)                    [ "$#" -ge 2 ] || die "Missing port"; LIGHTTPD_PORT="$2"; shift 2 ;;
			--bind-address)            [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
			--user)                    [ "$#" -ge 2 ] || die "Missing user"; LIGHTTPD_USER="$2"; shift 2 ;;
			--server-name)             [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
			--ssl-cert)                [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
			--ssl-key)                 [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
			--build-only)              BUILD_ONLY=1; shift 1 ;;
			-h|--help)               usage; exit 0 ;;
			*)                         usage >&2; die "Unknown argument: $1" ;;
		esac
	done

	case "${DRIVER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid driver: ${DRIVER}" ;; esac
	case "${LIGHTTPD_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${LIGHTTPD_APP}" ;; esac

	APP_TEMPLATE="${APP_DIR}/${LIGHTTPD_APP}.conf"
	[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${LIGHTTPD_APP} (missing ${APP_TEMPLATE})"
	[ -r "${LIGHTTPD_MODULES_MANIFEST}" ] || die "Missing Lighttpd modules manifest: ${LIGHTTPD_MODULES_MANIFEST}"

	for TPL in lighttpd.conf.tpl ssl-hardened.conf vhost-http.conf.tpl vhost-https.conf.tpl
	do
		[ -r "${TEMPLATE_DIR}/${TPL}" ] || die "Missing template file: ${TEMPLATE_DIR}/${TPL}"
	done

	if [ -n "${LIGHTTPD_VERSION}" ]; then
		case "${LIGHTTPD_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${LIGHTTPD_VERSION}" ;; esac
	fi
	case "${LIGHTTPD_PORT}" in ""|*[!0-9]*|0*) die "Invalid port: ${LIGHTTPD_PORT}" ;; esac
	[ "${#LIGHTTPD_PORT}" -gt 5 ] || [ "${LIGHTTPD_PORT}" -gt 65535 ] && die "Port out of range"

	if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
		[ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ] || die "Both --ssl-cert and --ssl-key must be provided together"
		[ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
		[ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
	fi

	PHP_FASTCGI_TARGET=""
	if [ "${LIGHTTPD_APP}" != "static" ]; then
		if [ -z "${PHP_SOCKET}" ]; then
			for SOCK in /run/php/php[0-9]*-fpm.sock /run/php/php-fpm.sock; do
				if [ -S "${SOCK}" ]; then
					PHP_SOCKET="${SOCK}"
					break
				fi
			done
			[ -n "${PHP_SOCKET}" ] || PHP_SOCKET="/run/php/php-fpm.sock"
		fi

		case "${PHP_SOCKET}" in
			/*)
				PHP_FASTCGI_TARGET="\"socket\" => \"${PHP_SOCKET}\""
				;;
			*:*)
				PHP_HOST="${PHP_SOCKET%:*}"
				PHP_PORT="${PHP_SOCKET##*:}"
				PHP_FASTCGI_TARGET="\"host\" => \"${PHP_HOST}\", \"port\" => ${PHP_PORT}"
				;;
			[0-9]*)
				PHP_FASTCGI_TARGET="\"host\" => \"127.0.0.1\", \"port\" => ${PHP_SOCKET}"
				;;
			*)
				die "Invalid PHP FastCGI target: ${PHP_SOCKET}"
				;;
		esac
	fi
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
	log "Checking existing installations (lighttpd, driver: ${DRIVER})"
	if [ "${BUILD_ONLY}" -eq 0 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"
		[ ! -x "${LIGHTTPD_BIN}" ] || die "Lighttpd is already installed at ${LIGHTTPD_BIN}."
	fi
	driver_check_existing
}

check_dependencies() {
	REQUIRED_PACKAGES="$("${GREP:-grep}" '^#: Requires:' "${DRIVER_FILE}" 2>/dev/null | "${SED:-sed}" -e 's/^#: Requires:[[:space:]]*//' | "${TR:-tr}" '\n' ' ' || true)"
	if [ -n "${REQUIRED_PACKAGES}" ]; then
		NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
		[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
		log "Installing prerequisites: ${REQUIRED_PACKAGES}"
		"${NALA_WRAPPER}" install -y ${REQUIRED_PACKAGES} || die "Prerequisite install failed"
	fi

	for CMD in "${GREP:-grep}" "${AWK:-awk}" "${SED:-sed}" "${SYSTEMCTL:-systemctl}" "${GETENT}" "${ID:-id}" "${GROUPADD}" "${USERADD}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}" "${LN:-ln}" "${RM:-rm}" "${WGET:-wget}" "${JOURNALCTL}" "${NPROC}" "${OPENSSL}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
	done

	driver_check_dependencies
}

prepare_environment() {
	"${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"
	"${GETENT}" group "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${LIGHTTPD_USER}"
	"${ID:-id}" "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${LIGHTTPD_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${LIGHTTPD_USER}"
	"${MKDIR:-mkdir}" -p "${WEBROOT}" "${LOGDIR}" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets" /var/cache/lighttpd/compress /run/lighttpd
}

resolve_auto_sizing() {
	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null || true)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024

	CPU_CORES="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
	[ -n "${CPU_CORES}" ] && [ "${CPU_CORES}" -gt 0 ] || CPU_CORES=1

	if [ "${TOTAL_MB}" -le 1536 ]; then
		LIGHTTPD_MAX_CONNECTIONS=1024
	elif [ "${TOTAL_MB}" -le 4096 ]; then
		LIGHTTPD_MAX_CONNECTIONS=4096
	else
		LIGHTTPD_MAX_CONNECTIONS=8192
	fi

	LIGHTTPD_MAX_FDS=$((LIGHTTPD_MAX_CONNECTIONS * 2))

	if [ "${CPU_CORES}" -le 1 ]; then
		LIGHTTPD_MAX_WORKERS=0
	else
		LIGHTTPD_MAX_WORKERS=$((CPU_CORES / 2))
		[ "${LIGHTTPD_MAX_WORKERS}" -gt 4 ] && LIGHTTPD_MAX_WORKERS=4
	fi

	log "Auto-sized Lighttpd (${TOTAL_MB}MB RAM, ${CPU_CORES} vCPU): max-connections=${LIGHTTPD_MAX_CONNECTIONS}, max-fds=${LIGHTTPD_MAX_FDS}, max-worker=${LIGHTTPD_MAX_WORKERS}"
}

render_template() {
	SRC_TPL="$1"
	DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__LIGHTTPD_USER__${SEP}${LIGHTTPD_USER}${SEP}g" \
		-e "s${SEP}__LIGHTTPD_MAX_CONNECTIONS__${SEP}${LIGHTTPD_MAX_CONNECTIONS}${SEP}g" \
		-e "s${SEP}__LIGHTTPD_MAX_FDS__${SEP}${LIGHTTPD_MAX_FDS}${SEP}g" \
		-e "s${SEP}__LIGHTTPD_MAX_WORKERS__${SEP}${LIGHTTPD_MAX_WORKERS}${SEP}g" \
		-e "s${SEP}__LOGDIR__${SEP}${LOGDIR}${SEP}g" \
		-e "s${SEP}__CONFIGDIR__${SEP}${CONFIGDIR}${SEP}g" \
		-e "s${SEP}__PORT__${SEP}${LIGHTTPD_PORT}${SEP}g" \
		-e "s${SEP}__BIND_LINE__${SEP}${BIND_LINE}${SEP}g" \
		-e "s${SEP}__SERVER_NAME_LINE__${SEP}${SERVER_NAME_LINE}${SEP}g" \
		-e "s${SEP}__WEBROOT__${SEP}${WEBROOT}${SEP}g" \
		-e "s${SEP}__SSL_CERT__${SEP}${SSL_CERT}${SEP}g" \
		-e "s${SEP}__SSL_KEY__${SEP}${SSL_KEY}${SEP}g" \
		-e "s${SEP}__PHP_SOCKET__${SEP}${PHP_SOCKET}${SEP}g" \
		-e "s${SEP}__PHP_FASTCGI_TARGET__${SEP}${PHP_FASTCGI_TARGET}${SEP}g" \
		"${SRC_TPL}" > "${DEST_CONF}"
}

configure_software() {
	resolve_auto_sizing

	[ "${BIND_ADDRESS}" = "0.0.0.0" ] && BIND_LINE="" || BIND_LINE="server.bind                 = \"${BIND_ADDRESS}\""

	if [ "${SERVER_NAME}" = "_" ]; then
		SERVER_NAME_LINE="# Default wildcard catch-all host"
	else
		PRIMARY_HOST="$("${PRINTF:-printf}" '%s' "${SERVER_NAME}" | "${AWK:-awk}" '{print $1}')"
		SERVER_NAME_LINE="server.name                 = \"${PRIMARY_HOST}\""
	fi

	log "Generating Lighttpd modules snippet from ${LIGHTTPD_MODULES_MANIFEST}"
	{
		"${PRINTF:-printf}" 'server.modules = (\n'
		FIRST_MOD=1
		while IFS= read -r MOD || [ -n "${MOD}" ]; do
			MOD="$("${PRINTF:-printf}" '%s' "${MOD}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
			[ -n "${MOD}" ] || continue
			if [ "${FIRST_MOD}" -eq 1 ]; then
				"${PRINTF:-printf}" '    "%s"' "${MOD}"
				FIRST_MOD=0
			else
				"${PRINTF:-printf}" ',\n    "%s"' "${MOD}"
			fi
		done < "${LIGHTTPD_MODULES_MANIFEST}"
		"${PRINTF:-printf}" '\n)\n'
	} > "${CONFIGDIR}/snippets/modules.conf"

	log "Writing shared Lighttpd configuration (app: ${LIGHTTPD_APP})"
	render_template "${TEMPLATE_DIR}/lighttpd.conf.tpl" "${CONFIGDIR}/lighttpd.conf"

	"${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
	render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

	"${RM:-rm}" -f "${CONFIGDIR}"/conf-enabled/*.conf
	if [ -n "${SSL_CERT}" ]; then
		render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/conf-enabled/10-vhost.conf"
	else
		render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/conf-enabled/10-vhost.conf"
	fi

	if [ ! -f "${WEBROOT}/index.html" ] && [ ! -f "${WEBROOT}/index.php" ]; then
		"${PRINTF:-printf}" '<h1>It works! (lighttpd / %s / %s)</h1>\n' "${DRIVER}" "${LIGHTTPD_APP}" > "${WEBROOT}/index.html"
	fi
}

apply_permissions() {
	"${CHOWN:-chown}" -R "${LIGHTTPD_USER}:${LIGHTTPD_USER}" "${WEBROOT}" "${LOGDIR}" /var/cache/lighttpd /run/lighttpd
	"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
	"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets"
	"${CHMOD:-chmod}" 644 "${CONFIGDIR}/lighttpd.conf" "${CONFIGDIR}"/conf-enabled/*.conf "${CONFIGDIR}"/snippets/*.conf
}

register_services() {
	driver_register_services
	"${SYSTEMCTL:-systemctl}" daemon-reload
	"${RUN_SERVICE_COMMAND}" lighttpd enable || die "Failed to enable lighttpd service."
}

activate_services() {
	log "Validating configuration and starting Lighttpd"
	"${LIGHTTPD_BIN}" -t -f "${CONFIGDIR}/lighttpd.conf" || die "Configuration test failed"
	if ! "${RUN_SERVICE_COMMAND}" lighttpd restart; then
		"${JOURNALCTL}" -u lighttpd.service -n 50 --no-pager >&2 || true
		die "Lighttpd failed to start."
	fi
}

verify_installation() {
	log "Verifying Lighttpd installation"
	"${LIGHTTPD_BIN}" -v
	"${LIGHTTPD_BIN}" -t -f "${CONFIGDIR}/lighttpd.conf"
	"${RUN_SERVICE_COMMAND}" lighttpd is-active >/dev/null 2>&1 || die "lighttpd service is not active."
	"${PRINTF:-printf}" "Lighttpd (%s / app: %s) ready on %s:%s\n" "${DRIVER}" "${LIGHTTPD_APP}" "${BIND_ADDRESS}" "${LIGHTTPD_PORT}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_existing_installation; check_dependencies
prepare_environment; driver_acquire_software; driver_install_software
[ "${BUILD_ONLY}" -eq 1 ] && exit 0
configure_software; apply_permissions; register_services; activate_services; verify_installation


