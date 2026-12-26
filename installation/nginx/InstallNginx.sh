#!/bin/sh
#: Name:        InstallNginx.sh
#: Purpose:     Modular NGINX / freenginx pluggable installer orchestrator (nala + source)
#: Author:      Peter Winter
#: Date:        26/12/2026
#: Version:     2.2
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

NGINX_FLAVOR="nginx"
DRIVER="nala"
WEBROOT="/var/www/html"
NGINX_APP="joomla"
PHP_SOCKET=""
PHP_FASTCGI_TARGET=""
NGINX_VERSION=""
NGINX_BRANCH="mainline"
NGINX_PORT=80
BIND_ADDRESS="0.0.0.0"
NGINX_USER="www-data"
SERVER_NAME="_"
SSL_CERT=""
SSL_KEY=""
BUILD_ONLY=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
APP_DIR="${APP_DIR:-${SCRIPT_DIR}/apps}"
UNIT="/etc/systemd/system/nginx.service"
TMP="/var/tmp/nginx-install-$$"
ARCH=""

NGINX_BIN="/usr/sbin/nginx"
CONFIGDIR="/etc/nginx"
LOGDIR="/var/log/nginx"
CPU_WORKERS=1
WORKER_CONNECTIONS=1024
WORKER_RLIMIT_NOFILE=2048
OPEN_FILE_CACHE_MAX=2000
FASTCGI_BUFFERS="8 16k"

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--flavour nginx|freenginx] [--driver nala|source] [OPTIONS]
  --flavour FLAVOR        nginx or freenginx (default: nginx; freenginx requires --driver source)
  --driver DRIVER         nala or source (default: nala)
  --webroot PATH          Default: /var/www/html
  --app APP               Application routing profile: joomla, wordpress, drupal, moodle, static (default: joomla)
  --php-socket TARGET     PHP-FPM socket (/run/php/php-fpm.sock) or TCP addr:port (127.0.0.1:9000)
  --php-listen TARGET     Alias for --php-socket
  --version VERSION       Required for source driver (e.g. 1.29.4 or 1.27.5)
  --branch BRANCH         mainline or stable (for nala driver, default: mainline)
  --port PORT             HTTP port (default: 80)
  --bind-address IP       Bind address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      server_name value (default: _)
  --ssl-cert PATH         SSL certificate path (enables HTTPS/HTTP2/HTTP3 QUIC)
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
			--flavour)                 [ "$#" -ge 2 ] || die "Missing flavour"; NGINX_FLAVOR="$2"; shift 2 ;;
			--driver)                  [ "$#" -ge 2 ] || die "Missing driver"; DRIVER="$2"; shift 2 ;;
			--webroot)                 [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
			--app)                     [ "$#" -ge 2 ] || die "Missing app"; NGINX_APP="$2"; shift 2 ;;
			--php-socket|--php-listen) [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
			--version)                 [ "$#" -ge 2 ] || die "Missing version"; NGINX_VERSION="$2"; shift 2 ;;
			--branch)                  [ "$#" -ge 2 ] || die "Missing branch"; NGINX_BRANCH="$2"; shift 2 ;;
			--port)                    [ "$#" -ge 2 ] || die "Missing port"; NGINX_PORT="$2"; shift 2 ;;
			--bind-address)            [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
			--user)                    [ "$#" -ge 2 ] || die "Missing user"; NGINX_USER="$2"; shift 2 ;;
			--server-name)             [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
			--ssl-cert)                [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
			--ssl-key)                 [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
			--build-only)              BUILD_ONLY=1; shift 1 ;;
			-h|--help)                 usage; exit 0 ;;
			*)                         usage >&2; die "Unknown argument: $1" ;;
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
		[ ! -x "${NGINX_BIN}" ] || die "NGINX is already installed at ${NGINX_BIN}."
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
	"${GETENT}" group "${NGINX_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${NGINX_USER}"
	"${ID:-id}" "${NGINX_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${NGINX_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${NGINX_USER}"
	"${MKDIR:-mkdir}" -p "${WEBROOT}" "${LOGDIR}" "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets" /var/cache/nginx
}

resolve_auto_sizing() {
	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null || true)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024

	CPU_WORKERS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
	[ -n "${CPU_WORKERS}" ] && [ "${CPU_WORKERS}" -gt 0 ] || CPU_WORKERS=1

	if [ "${TOTAL_MB}" -le 1536 ]; then
		WORKER_CONNECTIONS=1024
		OPEN_FILE_CACHE_MAX=2000
		FASTCGI_BUFFERS="8 16k"
	elif [ "${TOTAL_MB}" -le 4096 ]; then
		WORKER_CONNECTIONS=2048
		OPEN_FILE_CACHE_MAX=10000
		FASTCGI_BUFFERS="16 16k"
	else
		WORKER_CONNECTIONS=4096
		OPEN_FILE_CACHE_MAX=50000
		FASTCGI_BUFFERS="32 16k"
	fi

	WORKER_RLIMIT_NOFILE=$((WORKER_CONNECTIONS * 2))
	log "Auto-sized NGINX (${TOTAL_MB}MB RAM, ${CPU_WORKERS} vCPU): worker_connections=${WORKER_CONNECTIONS}, nofile=${WORKER_RLIMIT_NOFILE}, open_file_cache=${OPEN_FILE_CACHE_MAX}"
}

render_template() {
	SRC_TPL="$1"
	DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__NGINX_USER__${SEP}${NGINX_USER}${SEP}g" \
		-e "s${SEP}__CPU_WORKERS__${SEP}${CPU_WORKERS}${SEP}g" \
		-e "s${SEP}__WORKER_CONNECTIONS__${SEP}${WORKER_CONNECTIONS}${SEP}g" \
		-e "s${SEP}__WORKER_RLIMIT_NOFILE__${SEP}${WORKER_RLIMIT_NOFILE}${SEP}g" \
		-e "s${SEP}__OPEN_FILE_CACHE_MAX__${SEP}${OPEN_FILE_CACHE_MAX}${SEP}g" \
		-e "s${SEP}__FASTCGI_BUFFERS__${SEP}${FASTCGI_BUFFERS}${SEP}g" \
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
	resolve_auto_sizing

	[ "${BIND_ADDRESS}" = "0.0.0.0" ] && LISTEN_DIRECTIVE="${NGINX_PORT}" || LISTEN_DIRECTIVE="${BIND_ADDRESS}:${NGINX_PORT}"
	[ "${BIND_ADDRESS}" = "0.0.0.0" ] && SSL_TCP_LISTEN="443 ssl" || SSL_TCP_LISTEN="${BIND_ADDRESS}:443 ssl"
	[ "${BIND_ADDRESS}" = "0.0.0.0" ] && SSL_UDP_LISTEN="443 quic reuseport" || SSL_UDP_LISTEN="${BIND_ADDRESS}:443 quic reuseport"

	log "Writing shared NGINX configuration (app: ${NGINX_APP})"
	render_template "${TEMPLATE_DIR}/nginx.conf.tpl" "${CONFIGDIR}/nginx.conf"

	"${CP:-cp}" "${TEMPLATE_DIR}/ssl-quic-hardened.conf" "${CONFIGDIR}/snippets/ssl-quic-hardened.conf"
	render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

	if [ "${NGINX_FLAVOR}" = "freenginx" ] && "${NGINX_BIN}" -V 2>&1 | "${GREP:-grep}" -q 'headers-more-nginx-module'; then
		"${CP:-cp}" "${TEMPLATE_DIR}/headers-more.conf" "${CONFIGDIR}/snippets/security-headers.conf"
	else
		"${CP:-cp}" "${TEMPLATE_DIR}/headers-standard.conf" "${CONFIGDIR}/snippets/security-headers.conf"
	fi

	"${RM:-rm}" -f "${CONFIGDIR}/conf.d/default.conf"
	if [ -n "${SSL_CERT}" ]; then
		render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/conf.d/default.conf"
	else
		render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/conf.d/default.conf"
	fi

	if [ ! -f "${WEBROOT}/index.html" ] && [ ! -f "${WEBROOT}/index.php" ]; then
		"${PRINTF:-printf}" '<h1>It works! (%s / %s / %s)</h1>\n' "${NGINX_FLAVOR}" "${DRIVER}" "${NGINX_APP}" > "${WEBROOT}/index.html"
	fi
}

apply_permissions() {
	"${CHOWN:-chown}" -R "${NGINX_USER}:${NGINX_USER}" "${WEBROOT}" "${LOGDIR}" /var/cache/nginx
	"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
	"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets"
	"${CHMOD:-chmod}" 644 "${CONFIGDIR}/nginx.conf" "${CONFIGDIR}"/conf.d/*.conf "${CONFIGDIR}"/snippets/*.conf
}

register_services() {
	driver_register_services
	"${SYSTEMCTL:-systemctl}" daemon-reload
	"${RUN_SERVICE_COMMAND}" nginx enable || die "Failed to enable nginx service."
}

activate_services() {
	log "Validating configuration and starting ${NGINX_FLAVOR}"
	"${NGINX_BIN}" -t || die "Configuration test failed"
	if ! "${RUN_SERVICE_COMMAND}" nginx restart; then
		"${JOURNALCTL}" -u nginx.service -n 50 --no-pager >&2 || true
		die "NGINX failed to start."
	fi
}

verify_installation() {
	log "Verifying ${NGINX_FLAVOR} installation"
	"${NGINX_BIN}" -v
	"${NGINX_BIN}" -t
	"${RUN_SERVICE_COMMAND}" nginx is-active >/dev/null 2>&1 || die "nginx service is not active."
	"${PRINTF:-printf}" "%s (%s / app: %s) ready on %s\n" "${NGINX_FLAVOR}" "${DRIVER}" "${NGINX_APP}" "${LISTEN_DIRECTIVE}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_existing_installation; check_dependencies
prepare_environment; driver_acquire_software; driver_install_software
[ "${BUILD_ONLY}" -eq 1 ] && exit 0
configure_software; apply_permissions; register_services; activate_services; verify_installation






