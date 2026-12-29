#!/bin/sh
#: Name:        InstallApache.sh
#: Purpose:     Modular Apache HTTP Server pluggable installer orchestrator (nala + source)
#: Author:      Peter Winter
#: Date:        29/12/2026
#: Version:     2.4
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
APACHE_APP="joomla"
PHP_SOCKET=""
PHP_FASTCGI_TARGET=""
APACHE_VERSION=""
APR_VERSION="1.7.5"
APR_UTIL_VERSION="1.6.3"
APACHE_PORT=80
BIND_ADDRESS="0.0.0.0"
APACHE_USER="www-data"
SERVER_NAME="_"
SSL_CERT=""
SSL_KEY=""
BUILD_ONLY=0
CONFIGURE_ONLY=0

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
MANIFEST_DIR="${MANIFEST_DIR:-${SCRIPT_DIR}/manifests}"
APP_DIR="${APP_DIR:-${SCRIPT_DIR}/apps}"
APACHE_MODULES_MANIFEST="${APACHE_MODULES_MANIFEST:-${MANIFEST_DIR}/modules.manifest}"
UNIT="/etc/systemd/system/apache2.service"
TMP="/var/tmp/apache-install-$$"
ARCH=""

APACHE_BIN="/usr/sbin/apache2"
CONFIGDIR="/etc/apache2"
LOGDIR="/var/log/apache2"

SERVER_LIMIT=4
START_SERVERS=2
MIN_SPARE_THREADS=25
MAX_SPARE_THREADS=75
THREADS_PER_CHILD=25
MAX_WORKERS=100

usage() {
	"${CAT:-cat}" <<EOF
Usage: $0 [--driver nala|source] [OPTIONS]
  --driver DRIVER         nala or source (default: nala)
  --webroot PATH          Default: /var/www/html
  --app APP               Application routing profile: joomla, wordpress, drupal, moodle, static (default: joomla)
  --php-socket TARGET     PHP-FPM socket (/run/php/php-fpm.sock) or TCP addr:port (127.0.0.1:9000)
  --php-listen TARGET     Alias for --php-socket
  --version VERSION       Required for source driver (e.g. 2.4.66)
  --apr-version VER       APR version for source builds (default: 1.7.5)
  --apr-util-version VER  APR-Util version for source builds (default: 1.6.3)
  --port PORT             HTTP port (default: 80)
  --bind-address IP       Bind address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      ServerName value (default: _)
  --ssl-cert PATH         SSL certificate path (enables HTTPS/HTTP2)
  --ssl-key PATH          SSL private key path
  --build-only            Compile and stage binary release only (for upgrades)
  --configure-only        Skip package installation and configure vhost/SSL/services only (for snapshots)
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
			--app)                     [ "$#" -ge 2 ] || die "Missing app"; APACHE_APP="$2"; shift 2 ;;
			--php-socket|--php-listen) [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
			--version)                 [ "$#" -ge 2 ] || die "Missing version"; APACHE_VERSION="$2"; shift 2 ;;
			--apr-version)             [ "$#" -ge 2 ] || die "Missing apr-version"; APR_VERSION="$2"; shift 2 ;;
			--apr-util-version)        [ "$#" -ge 2 ] || die "Missing apr-util-version"; APR_UTIL_VERSION="$2"; shift 2 ;;
			--port)                    [ "$#" -ge 2 ] || die "Missing port"; APACHE_PORT="$2"; shift 2 ;;
			--bind-address)            [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
			--user)                    [ "$#" -ge 2 ] || die "Missing user"; APACHE_USER="$2"; shift 2 ;;
			--server-name)             [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
			--ssl-cert)                [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
			--ssl-key)                 [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
			--build-only)              BUILD_ONLY=1; shift 1 ;;
			--configure-only)          CONFIGURE_ONLY=1; shift 1 ;;
			-h|--help)               usage; exit 0 ;;
			*)                         usage >&2; die "Unknown argument: $1" ;;
		esac
	done

	case "${DRIVER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid driver: ${DRIVER}" ;; esac
	case "${APACHE_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${APACHE_APP}" ;; esac

	APP_TEMPLATE="${APP_DIR}/${APACHE_APP}.conf"
	[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${APACHE_APP} (missing ${APP_TEMPLATE})"
	[ -r "${APACHE_MODULES_MANIFEST}" ] || die "Missing Apache modules manifest: ${APACHE_MODULES_MANIFEST}"

	for TPL in apache2.conf.tpl ssl-hardened.conf vhost-http.conf.tpl vhost-https.conf.tpl
	do
		[ -r "${TEMPLATE_DIR}/${TPL}" ] || die "Missing template file: ${TEMPLATE_DIR}/${TPL}"
	done

	if [ -n "${APACHE_VERSION}" ]; then
		case "${APACHE_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${APACHE_VERSION}" ;; esac
	fi
	for V in "${APR_VERSION}" "${APR_UTIL_VERSION}"; do
		case "${V}" in ""|*[!0-9.]*|.*|*.|*..*) die "Invalid APR/APR-Util version: ${V}" ;; esac
	done

	case "${APACHE_PORT}" in ""|*[!0-9]*|0*) die "Invalid port: ${APACHE_PORT}" ;; esac
	[ "${#APACHE_PORT}" -gt 5 ] || [ "${APACHE_PORT}" -gt 65535 ] && die "Port out of range"

	if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
		[ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ] || die "Both --ssl-cert and --ssl-key must be provided together"
		[ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
		[ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
	fi

	PHP_FASTCGI_TARGET=""
	if [ "${APACHE_APP}" != "static" ]; then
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
			/*)     PHP_FASTCGI_TARGET="proxy:unix:${PHP_SOCKET}|fcgi://localhost" ;;
			*:*)    PHP_FASTCGI_TARGET="proxy:fcgi://${PHP_SOCKET}" ;;
			[0-9]*) PHP_FASTCGI_TARGET="proxy:fcgi://127.0.0.1:${PHP_SOCKET}" ;;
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
	log "Checking existing installations (apache, driver: ${DRIVER})"
	if [ "${CONFIGURE_ONLY}" -eq 1 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"
		[ -x "${APACHE_BIN}" ] || die "Cannot configure Apache: binary not found at ${APACHE_BIN}"
		return 0
	fi
	if [ "${BUILD_ONLY}" -eq 0 ]; then
		[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"
		[ ! -x "${APACHE_BIN}" ] || die "Apache is already installed at ${APACHE_BIN}."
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
	"${GETENT}" group "${APACHE_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${APACHE_USER}"
	"${ID:-id}" "${APACHE_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${APACHE_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${APACHE_USER}"
	"${MKDIR:-mkdir}" -p "${WEBROOT}" "${LOGDIR}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/snippets" /run/apache2
}

resolve_auto_sizing() {
	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null || true)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024

	CPU_CORES="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
	[ -n "${CPU_CORES}" ] && [ "${CPU_CORES}" -gt 0 ] || CPU_CORES=1

	THREADS_PER_CHILD=25
	MAX_WORKERS=$((CPU_CORES * 64))
	RAM_CAP=$((TOTAL_MB / 8))
	[ "${RAM_CAP}" -lt 64 ] && RAM_CAP=64
	[ "${RAM_CAP}" -lt "${MAX_WORKERS}" ] && MAX_WORKERS="${RAM_CAP}"

	SERVER_LIMIT=$((MAX_WORKERS / THREADS_PER_CHILD))
	[ "${SERVER_LIMIT}" -lt 2 ] && SERVER_LIMIT=2
	MAX_WORKERS=$((SERVER_LIMIT * THREADS_PER_CHILD))

	START_SERVERS=$((CPU_CORES))
	[ "${START_SERVERS}" -lt 1 ] && START_SERVERS=1
	[ "${START_SERVERS}" -gt 4 ] && START_SERVERS=4
	[ "${START_SERVERS}" -gt "${SERVER_LIMIT}" ] && START_SERVERS="${SERVER_LIMIT}"

	MIN_SPARE_THREADS=$((THREADS_PER_CHILD))
	MAX_SPARE_THREADS=$((THREADS_PER_CHILD * 3))
	[ "${MAX_SPARE_THREADS}" -gt "${MAX_WORKERS}" ] && MAX_SPARE_THREADS="${MAX_WORKERS}"

	log "Auto-sized Apache mpm_event (${TOTAL_MB}MB RAM, ${CPU_CORES} vCPU): ServerLimit=${SERVER_LIMIT}, MaxRequestWorkers=${MAX_WORKERS}, ThreadsPerChild=${THREADS_PER_CHILD}"
}

render_template() {
	SRC_TPL="$1"
	DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__APACHE_USER__${SEP}${APACHE_USER}${SEP}g" \
		-e "s${SEP}__SERVER_LIMIT__${SEP}${SERVER_LIMIT}${SEP}g" \
		-e "s${SEP}__START_SERVERS__${SEP}${START_SERVERS}${SEP}g" \
		-e "s${SEP}__MIN_SPARE_THREADS__${SEP}${MIN_SPARE_THREADS}${SEP}g" \
		-e "s${SEP}__MAX_SPARE_THREADS__${SEP}${MAX_SPARE_THREADS}${SEP}g" \
		-e "s${SEP}__THREADS_PER_CHILD__${SEP}${THREADS_PER_CHILD}${SEP}g" \
		-e "s${SEP}__MAX_WORKERS__${SEP}${MAX_WORKERS}${SEP}g" \
		-e "s${SEP}__LOGDIR__${SEP}${LOGDIR}${SEP}g" \
		-e "s${SEP}__CONFIGDIR__${SEP}${CONFIGDIR}${SEP}g" \
		-e "s${SEP}__LISTEN_DIRECTIVE__${SEP}${LISTEN_DIRECTIVE}${SEP}g" \
		-e "s${SEP}__SSL_LISTEN_DIRECTIVE__${SEP}${SSL_LISTEN_DIRECTIVE}${SEP}g" \
		-e "s${SEP}__PRIMARY_SERVER_NAME__${SEP}${PRIMARY_SERVER_NAME}${SEP}g" \
		-e "s${SEP}__SERVER_ALIAS_LINE__${SEP}${SERVER_ALIAS_LINE}${SEP}g" \
		-e "s${SEP}__WEBROOT__${SEP}${WEBROOT}${SEP}g" \
		-e "s${SEP}__SSL_CERT__${SEP}${SSL_CERT}${SEP}g" \
		-e "s${SEP}__SSL_KEY__${SEP}${SSL_KEY}${SEP}g" \
		-e "s${SEP}__PHP_SOCKET__${SEP}${PHP_SOCKET}${SEP}g" \
		-e "s${SEP}__PHP_FASTCGI_TARGET__${SEP}${PHP_FASTCGI_TARGET}${SEP}g" \
		"${SRC_TPL}" > "${DEST_CONF}"
}
configure_software() {
	resolve_auto_sizing

	[ "${BIND_ADDRESS}" = "0.0.0.0" ] && LISTEN_DIRECTIVE="${APACHE_PORT}" || LISTEN_DIRECTIVE="${BIND_ADDRESS}:${APACHE_PORT}"
	[ "${BIND_ADDRESS}" = "0.0.0.0" ] && SSL_LISTEN_DIRECTIVE="443" || SSL_LISTEN_DIRECTIVE="${BIND_ADDRESS}:443"

	if [ "${SERVER_NAME}" = "_" ]; then
		PRIMARY_SERVER_NAME="localhost"
		SERVER_ALIAS_LINE=""
	else
		PRIMARY_SERVER_NAME="$("${PRINTF:-printf}" '%s' "${SERVER_NAME}" | "${AWK:-awk}" '{print $1}')"
		EXTRA_ALIASES="$("${PRINTF:-printf}" '%s' "${SERVER_NAME}" | "${AWK:-awk}" '{$1=""; sub(/^[[:space:]]+/, ""); print}')"
		[ -n "${EXTRA_ALIASES}" ] && SERVER_ALIAS_LINE="    ServerAlias ${EXTRA_ALIASES}" || SERVER_ALIAS_LINE=""
	fi

	log "Writing shared Apache configuration (app: ${APACHE_APP})"
	render_template "${TEMPLATE_DIR}/apache2.conf.tpl" "${CONFIGDIR}/apache2.conf"

	"${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
	render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

	if [ "${DRIVER}" = "source" ]; then
		{
			"${PRINTF:-printf}" 'LoadModule unixd_module modules/mod_unixd.so\n'
			"${PRINTF:-printf}" 'LoadModule log_config_module modules/mod_log_config.so\n'
			while IFS= read -r MOD || [ -n "${MOD}" ]; do
				MOD="$("${PRINTF:-printf}" '%s' "${MOD}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
				[ -n "${MOD}" ] || continue
				"${PRINTF:-printf}" 'LoadModule %s_module modules/mod_%s.so\n' "${MOD}" "${MOD}"
			done < "${APACHE_MODULES_MANIFEST}"
		} > "${CONFIGDIR}/snippets/modules.conf"
	else
		"${CAT:-cat}" > "${CONFIGDIR}/snippets/modules.conf" <<'EOF'
IncludeOptional /etc/apache2/mods-enabled/*.load
IncludeOptional /etc/apache2/mods-enabled/*.conf
EOF
	fi

	"${RM:-rm}" -f "${CONFIGDIR}"/conf-enabled/*.conf "${CONFIGDIR}"/sites-enabled/*.conf

	if [ -n "${SSL_CERT}" ]; then
		render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/sites-enabled/000-default.conf"
	else
		render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/sites-enabled/000-default.conf"
	fi

	if [ ! -f "${WEBROOT}/index.html" ] && [ ! -f "${WEBROOT}/index.php" ]; then
		"${PRINTF:-printf}" '<h1>It works! (apache / %s / %s)</h1>\n' "${DRIVER}" "${APACHE_APP}" > "${WEBROOT}/index.html"
	fi
}

apply_permissions() {
	"${CHOWN:-chown}" -R "${APACHE_USER}:${APACHE_USER}" "${WEBROOT}" "${LOGDIR}" /run/apache2
	"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
	"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/snippets"
	"${CHMOD:-chmod}" 644 "${CONFIGDIR}/apache2.conf" "${CONFIGDIR}"/sites-enabled/*.conf "${CONFIGDIR}"/snippets/*.conf
}

register_services() {
	driver_register_services
	"${SYSTEMCTL:-systemctl}" daemon-reload
	"${RUN_SERVICE_COMMAND}" apache2 enable || die "Failed to enable apache2 service."
}

activate_services() {
	log "Validating configuration and starting Apache"
	if command -v apache2ctl >/dev/null 2>&1; then
		apache2ctl -t || die "Configuration test failed"
	else
		"${APACHE_BIN}" -f "${CONFIGDIR}/apache2.conf" -t || die "Configuration test failed"
	fi

	if ! "${RUN_SERVICE_COMMAND}" apache2 restart; then
		"${JOURNALCTL}" -u apache2.service -n 50 --no-pager >&2 || true
		die "Apache failed to start."
	fi
}

verify_installation() {
	log "Verifying Apache installation"
	"${APACHE_BIN}" -v
	if command -v apache2ctl >/dev/null 2>&1; then
		apache2ctl -t
	else
		"${APACHE_BIN}" -f "${CONFIGDIR}/apache2.conf" -t
	fi
	"${RUN_SERVICE_COMMAND}" apache2 is-active >/dev/null 2>&1 || die "apache2 service is not active."
	"${PRINTF:-printf}" "Apache (%s / app: %s) ready on %s\n" "${DRIVER}" "${APACHE_APP}" "${LISTEN_DIRECTIVE}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_existing_installation
if [ "${CONFIGURE_ONLY}" -eq 1 ]; then
	prepare_environment; configure_software; apply_permissions; register_services; activate_services; verify_installation
	exit 0
fi

check_dependencies; prepare_environment; driver_acquire_software; driver_install_software
[ "${BUILD_ONLY}" -eq 1 ] && exit 0
configure_software; apply_permissions; register_services; activate_services; verify_installation
