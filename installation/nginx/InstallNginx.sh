#!/bin/sh
#: Name:        InstallNginx.sh
#: Purpose:     Modular NGINX & freenginx pluggable installer orchestrator
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.7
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

NGINX_FLAVOR="nginx"
DRIVER="nala"
NGINX_VERSION=""
NGINX_BRANCH="mainline"
NGINX_PORT="80"
BIND_ADDRESS="0.0.0.0"
NGINX_USER="www-data"
NGINX_APP="static"
PHP_SOCKET=""
SSL_CERT=""
SSL_KEY=""
SERVER_NAME="_"
BUILD_ONLY=0

DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/nginx/drivers}"
APP_DIR="${APP_DIR:-${HOME}/installation/nginx/apps}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${HOME}/installation/nginx/templates}"
WEBROOT="/var/www/html"
LOGDIR="/var/log/nginx"
CONFIGDIR="/etc/nginx"
CONFIG_FILE="${CONFIGDIR}/nginx.conf"
UNIT="/etc/systemd/system/nginx.service"
TMP="/var/tmp/nginx-install-$$"
ARCH=""
NGINX_BIN="/usr/sbin/nginx"

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--flavour nginx|freenginx] [--driver nala|source] [--app NAME] [OPTIONS]
  --flavour FLAVOR        nginx or freenginx (default: nginx)
  --driver DRIVER         nala or source (default: nala for nginx, source for freenginx)
  --webroot WEBROOT       webroot of the application (for example: /var/www/html/joomla)
  --app NAME              App template in apps/ (e.g. static, joomla, wordpress, drupal, moodle)
  --php-socket PATH       PHP-FPM Unix socket (auto-detected if omitted for PHP apps)
  --version VERSION       Version number (required for source)
  --branch BRANCH         mainline or stable (default: mainline)
  --port PORT             HTTP port (default: 80)
  --bind-address ADDRESS  Listen address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      Vhost server_name (default: _)
  --ssl-cert PATH         TLS fullchain cert (enables TLS 1.3 + HTTP/3)
  --ssl-key PATH          TLS private key
  --build-only            Compile and stage binary release only (for zero-downtime upgrades)
EOF
}

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

validate_arguments() {
	while [ "$#" -gt 0 ]
	do
		case "$1" in
			--flavour)               [ "$#" -ge 2 ] || die "Missing flavour"; NGINX_FLAVOR="$2"; shift 2 ;;
			--driver)                [ "$#" -ge 2 ] || die "Missing driver"; DRIVER="$2"; shift 2 ;;
			--webroot)               [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
			--app)                   [ "$#" -ge 2 ] || die "Missing app"; NGINX_APP="$2"; shift 2 ;;
			--php-socket|--php-listen) [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
			--version)               [ "$#" -ge 2 ] || die "Missing version"; NGINX_VERSION="$2"; shift 2 ;;
			--branch)                [ "$#" -ge 2 ] || die "Missing branch"; NGINX_BRANCH="$2"; shift 2 ;;
			--port)                  [ "$#" -ge 2 ] || die "Missing port"; NGINX_PORT="$2"; shift 2 ;;
			--bind-address)          [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
			--user)                  [ "$#" -ge 2 ] || die "Missing user"; NGINX_USER="$2"; shift 2 ;;
			--server-name)           [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
			--ssl-cert)              [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
			--ssl-key)               [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
			--build-only)            BUILD_ONLY=1; shift 1 ;;
			-h|--help)               usage; exit 0 ;;
			*)                       usage >&2; die "Unknown argument: $1" ;;
		esac
	done

	case "${NGINX_FLAVOR}" in nginx|freenginx) ;; *) die "Unsupported flavour: ${NGINX_FLAVOR}" ;; esac
	case "${DRIVER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid driver: ${DRIVER}" ;; esac
	[ "${NGINX_FLAVOR}" = "freenginx" ] && [ "${DRIVER}" != "source" ] && die "freenginx requires explicit --driver source"
	case "${NGINX_BRANCH}" in mainline|stable) ;; *) die "Unsupported branch: ${NGINX_BRANCH}" ;; esac

	case "${NGINX_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${NGINX_APP}" ;; esac
	APP_TEMPLATE="${APP_DIR}/${NGINX_APP}.conf"
	[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${NGINX_APP} (missing ${APP_TEMPLATE})"

	for TPL in nginx.conf.tpl ssl-quic-hardened.conf headers-more.conf headers-standard.conf vhost-http.conf.tpl vhost-https.conf.tpl
	do
		[ -r "${TEMPLATE_DIR}/${TPL}" ] || die "Missing template file: ${TEMPLATE_DIR}/${TPL}"
	done

	if [ -n "${NGINX_VERSION}" ]; then
		case "${NGINX_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${NGINX_VERSION}" ;; esac
	fi
	case "${NGINX_PORT}" in ""|*[!0-9]*|0*) die "Invalid port: ${NGINX_PORT}" ;; esac
	[ "${#NGINX_PORT}" -gt 5 ] || [ "${NGINX_PORT}" -gt 65535 ] && die "Port out of range"

	if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
		[ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ] || die "Both --ssl-cert and --ssl-key must be provided together"
		[ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
		[ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
	fi

	PHP_FASTCGI_TARGET=""
	if [ "${NGINX_APP}" != "static" ]; then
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
			/*)     PHP_FASTCGI_TARGET="unix:${PHP_SOCKET}" ;;
			*:*)    PHP_FASTCGI_TARGET="${PHP_SOCKET}" ;;
			[0-9]*) PHP_FASTCGI_TARGET="127.0.0.1:${PHP_SOCKET}" ;;
			*)      die "Invalid PHP FastCGI target: ${PHP_SOCKET}" ;;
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
	log "Checking existing installations (flavour: ${NGINX_FLAVOR}, driver: ${DRIVER})"
	if [ "${BUILD_ONLY}" -eq 0 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"
		"${RUN_SERVICE_COMMAND}" nginx is-active >/dev/null 2>&1 && die "NGINX service already running."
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
	"${GETENT}" group "${NGINX_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${NGINX_USER}"
	"${ID:-id}" "${NGINX_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${NGINX_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${NGINX_USER}"
}

render_template() {
	SRC_TPL="$1"
	DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__NGINX_USER__${SEP}${NGINX_USER}${SEP}g" \
		-e "s${SEP}__CPU_WORKERS__${SEP}${CPU_WORKERS}${SEP}g" \
		-e "s${SEP}__LOGDIR__${SEP}${LOGDIR}${SEP}g" \
		-e "s${SEP}__CONFIGDIR__${SEP}${CONFIGDIR}${SEP}g" \
		-e "s${SEP}__LISTEN_DIRECTIVE__${SEP}${LISTEN_DIRECTIVE}${SEP}g" \
		-e "s${SEP}__SSL_TCP_LISTEN__${SEP}${SSL_TCP_LISTEN}${SEP}g" \
		-e "s${SEP}__SSL_UDP_LISTEN__${SEP}${SSL_UDP_LISTEN}${SEP}g" \
		-e "s${SEP}__SERVER_NAME__${SEP}${SERVER_NAME}${SEP}g" \
		-e "s${SEP}__WEBROOT__${SEP}${WEBROOT}${SEP}g" \
		-e "s${SEP}__SSL_CERT__${SEP}${SSL_CERT}${SEP}g" \
		-e "s${SEP}__SSL_KEY__${SEP}${SSL_KEY}${SEP}g" \
		-e "s${SEP}__PHP_SOCKET__${SEP}${PHP_SOCKET}${SEP}g" \
		-e "s${SEP}__PHP_FASTCGI_TARGET__${SEP}${PHP_FASTCGI_TARGET}${SEP}g" \
		"${SRC_TPL}" > "${DEST_CONF}"
}


configure_software() {
	log "Writing shared ${NGINX_FLAVOR} configuration (app: ${NGINX_APP})"
	"${MKDIR:-mkdir}" -p "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets" "${WEBROOT}" "${LOGDIR}" /var/cache/nginx
	"${RM:-rm}" -f "${CONFIG_FILE}"

	CPU_WORKERS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" 'auto')"
	if [ "${BIND_ADDRESS}" = "0.0.0.0" ]; then
		LISTEN_DIRECTIVE="${NGINX_PORT} default_server"
		SSL_TCP_LISTEN="443 ssl"
		SSL_UDP_LISTEN="443 quic reuseport"
	else
		LISTEN_DIRECTIVE="${BIND_ADDRESS}:${NGINX_PORT} default_server"
		SSL_TCP_LISTEN="${BIND_ADDRESS}:443 ssl"
		SSL_UDP_LISTEN="${BIND_ADDRESS}:443 quic reuseport"
	fi

	render_template "${TEMPLATE_DIR}/nginx.conf.tpl" "${CONFIG_FILE}"

	if "${NGINX_BIN}" -V 2>&1 | "${GREP:-grep}" -q "ngx_brotli"; then
		"${SED:-sed}" -i 's|__BROTLI_BLOCK__|    brotli on;\n    brotli_comp_level 5;\n    brotli_types text/plain text/css text/xml application/json application/javascript application/xml+rss application/atom+xml image/svg+xml;|' "${CONFIG_FILE}"
	else
		"${SED:-sed}" -i '/__BROTLI_BLOCK__/d' "${CONFIG_FILE}"
	fi

	if "${NGINX_BIN}" -V 2>&1 | "${GREP:-grep}" -q "headers-more"; then
		"${SED:-sed}" -i 's|__HEADERS_CLEAR_BLOCK__|    more_clear_headers Server X-Powered-By X-AspNet-Version X-Runtime;|' "${CONFIG_FILE}"
		"${CAT:-cat}" "${TEMPLATE_DIR}/ssl-quic-hardened.conf" "${TEMPLATE_DIR}/headers-more.conf" > "${CONFIGDIR}/snippets/ssl-quic-hardened.conf"
	else
		"${SED:-sed}" -i '/__HEADERS_CLEAR_BLOCK__/d' "${CONFIG_FILE}"
		"${CAT:-cat}" "${TEMPLATE_DIR}/ssl-quic-hardened.conf" "${TEMPLATE_DIR}/headers-standard.conf" > "${CONFIGDIR}/snippets/ssl-quic-hardened.conf"
	fi

	render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

	if [ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ]; then
		render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/conf.d/default.conf"
	else
		render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/conf.d/default.conf"
	fi

	[ -f "${WEBROOT}/index.html" ] || "${PRINTF:-printf}" '<h1>%s Ready</h1>\n' "${NGINX_FLAVOR}" > "${WEBROOT}/index.html"
	driver_configure_backend
}

apply_permissions() {
	"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
	"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets"
	"${CHMOD:-chmod}" 644 "${CONFIG_FILE}" "${CONFIGDIR}/conf.d/default.conf" "${CONFIGDIR}/snippets/"*.conf
	"${CHOWN:-chown}" -R "${NGINX_USER}:${NGINX_USER}" "${LOGDIR}" /var/cache/nginx "${WEBROOT}"
	"${CHMOD:-chmod}" 750 "${LOGDIR}" && "${CHMOD:-chmod}" 755 "${WEBROOT}"
}

register_services() {
	driver_register_services
	"${SYSTEMCTL:-systemctl}" daemon-reload
	"${RUN_SERVICE_COMMAND}" nginx enable || die "Failed to enable nginx service."
}

activate_services() {
	"${NGINX_BIN}" -t || die "Configuration syntax check failed."
	if ! "${RUN_SERVICE_COMMAND}" nginx restart; then
		"${JOURNALCTL}" -u nginx.service -n 50 --no-pager >&2 || true
		[ -f "${LOGDIR}/error.log" ] && "${CAT:-cat}" "${LOGDIR}/error.log" >&2
		die "${NGINX_FLAVOR} failed to start."
	fi
}

verify_installation() {
	"${NGINX_BIN}" -v
	"${RUN_SERVICE_COMMAND}" nginx is-active >/dev/null 2>&1 || die "nginx service is not active."
	"${PRINTF:-printf}" "%s (%s/%s) ready on %s:%s\n" "${NGINX_FLAVOR}" "${DRIVER}" "${NGINX_APP}" "${BIND_ADDRESS}" "${NGINX_PORT}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_existing_installation; check_dependencies
prepare_environment; driver_acquire_software; driver_install_software
[ "${BUILD_ONLY}" -eq 1 ] && exit 0
configure_software; apply_permissions; register_services; activate_services; verify_installation






