#!/bin/sh
#: Name:        InstallLighttpd.sh
#: Purpose:     Modular Lighttpd pluggable installer orchestrator
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.6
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
LIGHTTPD_VERSION=""
LIGHTTPD_PORT="80"
BIND_ADDRESS="0.0.0.0"
LIGHTTPD_USER="www-data"
LIGHTTPD_APP="static"
PHP_SOCKET=""
SSL_CERT=""
SSL_KEY=""
SERVER_NAME="_"
BUILD_ONLY=0

DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/lighttpd/drivers}"
APP_DIR="${APP_DIR:-${HOME}/installation/lighttpd/apps}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${HOME}/installation/lighttpd/templates}"
WEBROOT="/var/www/html"
LOGDIR="/var/log/lighttpd"
CONFIGDIR="/etc/lighttpd"
CONFIG_FILE="${CONFIGDIR}/lighttpd.conf"
UNIT="/etc/systemd/system/lighttpd.service"
TMP="/var/tmp/lighttpd-install-$$"
ARCH=""
LIGHTTPD_BIN="/usr/sbin/lighttpd"

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--driver nala|source] [--app NAME] [OPTIONS]
  --driver DRIVER         nala or source (default: nala)
  --webroot WEBROOT       webroot of the application (for example: /var/www/html/joomla)
  --app NAME              App template in apps/ (e.g. static, joomla, wordpress, drupal, moodle)
  --php-socket PATH       PHP-FPM Unix socket (auto-detected if omitted for PHP apps)
  --version VERSION       Version number (required for source, e.g. 1.4.82)
  --port PORT             HTTP port (default: 80)
  --bind-address ADDRESS  Listen address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      Vhost host match (default: _)
  --ssl-cert PATH         TLS fullchain cert (enables TLS 1.3 + HTTP/2)
  --ssl-key PATH          TLS private key
  --build-only            Compile and stage binary release only (for upgrades)
EOF
}

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

validate_arguments() {
	while [ "$#" -gt 0 ]
	do
		case "$1" in
			--driver)                [ "$#" -ge 2 ] || die "Missing driver"; DRIVER="$2"; shift 2 ;;
			--webroot)               [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
			--app)                   [ "$#" -ge 2 ] || die "Missing app"; LIGHTTPD_APP="$2"; shift 2 ;;
			--php-socket|--php-listen) [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
			--version)               [ "$#" -ge 2 ] || die "Missing version"; LIGHTTPD_VERSION="$2"; shift 2 ;;
			--port)                  [ "$#" -ge 2 ] || die "Missing port"; LIGHTTPD_PORT="$2"; shift 2 ;;
			--bind-address)          [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
			--user)                  [ "$#" -ge 2 ] || die "Missing user"; LIGHTTPD_USER="$2"; shift 2 ;;
			--server-name)           [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
			--ssl-cert)              [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
			--ssl-key)               [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
			--build-only)            BUILD_ONLY=1; shift 1 ;;
			-h|--help)               usage; exit 0 ;;
			*)                       usage >&2; die "Unknown argument: $1" ;;
		esac
	done

	case "${DRIVER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid driver: ${DRIVER}" ;; esac
	case "${LIGHTTPD_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${LIGHTTPD_APP}" ;; esac

	APP_TEMPLATE="${APP_DIR}/${LIGHTTPD_APP}.conf"
	[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${LIGHTTPD_APP} (missing ${APP_TEMPLATE})"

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
	log "Checking existing installations (service: lighttpd, driver: ${DRIVER})"
	if [ "${BUILD_ONLY}" -eq 0 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"
		"${RUN_SERVICE_COMMAND}" lighttpd is-active >/dev/null 2>&1 && die "Lighttpd service already running."
		[ ! -f "${CONFIG_FILE}" ] || [ -L "${CONFIG_FILE}" ] || die "Existing config: ${CONFIG_FILE}"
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

	for CMD in "${GREP:-grep}" "${AWK:-awk}" "${SED:-sed}" "${FIND:-find}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}" "${LN:-ln}" "${RM:-rm}" "${SYSTEMCTL:-systemctl}" "${GETENT}" "${ID:-id}" "${GROUPADD}" "${USERADD}" "${JOURNALCTL}" "${NPROC}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
	done
	driver_check_dependencies
}

prepare_environment() {
	"${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"
	"${GETENT}" group "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${LIGHTTPD_USER}"
	"${ID:-id}" "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${LIGHTTPD_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${LIGHTTPD_USER}"
}

render_template() {
	SRC_TPL="$1"
	DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__LIGHTTPD_USER__${SEP}${LIGHTTPD_USER}${SEP}g" \
		-e "s${SEP}__LOGDIR__${SEP}${LOGDIR}${SEP}g" \
		-e "s${SEP}__CONFIGDIR__${SEP}${CONFIGDIR}${SEP}g" \
		-e "s${SEP}__BIND_DIRECTIVE__${SEP}${BIND_DIRECTIVE}${SEP}g" \
		-e "s${SEP}__HOST_CONDITION__${SEP}${HOST_CONDITION}${SEP}g" \
		-e "s${SEP}__WEBROOT__${SEP}${WEBROOT}${SEP}g" \
		-e "s${SEP}__SSL_CERT__${SEP}${SSL_CERT}${SEP}g" \
		-e "s${SEP}__SSL_KEY__${SEP}${SSL_KEY}${SEP}g" \
		-e "s${SEP}__PHP_SOCKET__${SEP}${PHP_SOCKET}${SEP}g" \
		-e "s${SEP}__PHP_FASTCGI_TARGET__${SEP}${PHP_FASTCGI_TARGET}${SEP}g" \
		"${SRC_TPL}" > "${DEST_CONF}"
}

configure_software() {
	log "Writing shared Lighttpd configuration (app: ${LIGHTTPD_APP})"
	"${MKDIR:-mkdir}" -p "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets" "${WEBROOT}" "${LOGDIR}" /var/cache/lighttpd/uploads /var/run/lighttpd
	"${RM:-rm}" -f "${CONFIG_FILE}" "${CONFIGDIR}/conf-enabled/"*.conf

	if [ "${BIND_ADDRESS}" = "0.0.0.0" ]; then
		BIND_DIRECTIVE="server.port = ${LIGHTTPD_PORT}"
	else
		BIND_DIRECTIVE="server.bind = \"${BIND_ADDRESS}\"\nserver.port = ${LIGHTTPD_PORT}"
	fi

	if [ "${SERVER_NAME}" = "_" ] || [ -z "${SERVER_NAME}" ]; then
		HOST_CONDITION='=~ ".*"'
	else
		REGEX_HOSTS="$("${PRINTF:-printf}" '%s' "${SERVER_NAME}" | "${SED:-sed}" -e 's/\./\\./g' -e 's/[[:space:]]\+/|/g')"
		HOST_CONDITION="=~ \"^(${REGEX_HOSTS})(:[0-9]+)?$\""
	fi

	render_template "${TEMPLATE_DIR}/lighttpd.conf.tpl" "${CONFIG_FILE}"
	"${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
	render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

	if [ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ]; then
		render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/conf-enabled/10-vhost.conf"
	else
		render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/conf-enabled/10-vhost.conf"
	fi

	[ -f "${WEBROOT}/index.html" ] || "${PRINTF:-printf}" '<h1>Lighttpd Ready</h1>\n' > "${WEBROOT}/index.html"
	driver_configure_backend
}

apply_permissions() {
	"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
	"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets"
	"${CHMOD:-chmod}" 644 "${CONFIG_FILE}" "${CONFIGDIR}/conf-enabled/"*.conf "${CONFIGDIR}/snippets/"*.conf
	"${CHOWN:-chown}" -R "${LIGHTTPD_USER}:${LIGHTTPD_USER}" "${LOGDIR}" /var/cache/lighttpd /var/run/lighttpd "${WEBROOT}"
	"${CHMOD:-chmod}" 750 "${LOGDIR}" && "${CHMOD:-chmod}" 755 "${WEBROOT}"
}

register_services() {
	driver_register_services
	"${SYSTEMCTL:-systemctl}" daemon-reload
	"${RUN_SERVICE_COMMAND}" lighttpd enable || die "Failed to enable lighttpd service."
}

activate_services() {
	"${LIGHTTPD_BIN}" -tt -f "${CONFIG_FILE}" || die "Lighttpd configuration syntax check failed."
	if ! "${RUN_SERVICE_COMMAND}" lighttpd restart; then
		"${JOURNALCTL}" -u lighttpd.service -n 50 --no-pager >&2 || true
		[ -f "${LOGDIR}/error.log" ] && "${CAT:-cat}" "${LOGDIR}/error.log" >&2
		die "Lighttpd failed to start."
	fi
}

verify_installation() {
	"${LIGHTTPD_BIN}" -v
	"${RUN_SERVICE_COMMAND}" lighttpd is-active >/dev/null 2>&1 || die "lighttpd service is not active."
	"${PRINTF:-printf}" "lighttpd (%s/%s) ready on %s:%s\n" "${DRIVER}" "${LIGHTTPD_APP}" "${BIND_ADDRESS}" "${LIGHTTPD_PORT}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_existing_installation; check_dependencies
prepare_environment; driver_acquire_software; driver_install_software
[ "${BUILD_ONLY}" -eq 1 ] && exit 0
configure_software; apply_permissions; register_services; activate_services; verify_installation

