#!/bin/sh
#: Name:        ConfigureApache.sh
#: Purpose:     Renders Apache vhost, SSL, PHP-FPM routing & permissions, then activates apache2.
#:              Safe to run on both fresh builds and golden snapshot deployments.
#: Author:      Peter Winter
#: Date:        29/12/2026
#: Version:     3.0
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

GETENT="${GETENT:-$(command -v getent 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/getent')}"
GROUPADD="${GROUPADD:-$(command -v groupadd 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/groupadd')}"
USERADD="${USERADD:-$(command -v useradd 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/useradd')}"
JOURNALCTL="${JOURNALCTL:-$(command -v journalctl 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/journalctl')}"
NPROC="${NPROC:-$(command -v nproc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/nproc')}"
RUN_SERVICE_COMMAND="${RUN_SERVICE_COMMAND:-${HOME}/utilities/processing/RunServiceCommand.sh}"

DRIVER="nala"
WEBROOT="/var/www/html"
APACHE_APP="joomla"
PHP_SOCKET=""
PHP_FASTCGI_TARGET=""
APACHE_PORT=80
BIND_ADDRESS="0.0.0.0"
APACHE_USER="www-data"
SERVER_NAME="_"
SSL_CERT=""
SSL_KEY=""

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
MANIFEST_DIR="${MANIFEST_DIR:-${SCRIPT_DIR}/manifests}"
APP_DIR="${APP_DIR:-${SCRIPT_DIR}/apps}"
APACHE_MODULES_MANIFEST="${APACHE_MODULES_MANIFEST:-${MANIFEST_DIR}/modules.manifest}"
UNIT="/etc/systemd/system/apache2.service"

APACHE_BIN="/usr/sbin/apache2"
CONFIGDIR="/etc/apache2"
LOGDIR="/var/log/apache2"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--driver)                  DRIVER="$2"; shift 2 ;;
		--webroot)                 WEBROOT="$2"; shift 2 ;;
		--app)                     APACHE_APP="$2"; shift 2 ;;
		--php-socket|--php-listen) PHP_SOCKET="$2"; shift 2 ;;
		--port)                    APACHE_PORT="$2"; shift 2 ;;
		--bind-address)            BIND_ADDRESS="$2"; shift 2 ;;
		--user)                    APACHE_USER="$2"; shift 2 ;;
		--server-name)             SERVER_NAME="$2"; shift 2 ;;
		--ssl-cert)                SSL_CERT="$2"; shift 2 ;;
		--ssl-key)                 SSL_KEY="$2"; shift 2 ;;
		*)                         shift 1 ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -x "${APACHE_BIN}" ] || die "Apache binary not found at ${APACHE_BIN} — run InstallApache.sh first."
[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"

DRIVER_FILE="${DRIVER_DIR}/${DRIVER}.sh"
[ -r "${DRIVER_FILE}" ] || die "Driver file not found: ${DRIVER_FILE}"
. "${DRIVER_FILE}"

APP_TEMPLATE="${APP_DIR}/${APACHE_APP}.conf"
[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${APACHE_APP}"
for TPL in apache2.conf.tpl ssl-hardened.conf vhost-http.conf.tpl vhost-https.conf.tpl; do
	[ -r "${TEMPLATE_DIR}/${TPL}" ] || die "Missing template file: ${TEMPLATE_DIR}/${TPL}"
done

if [ -r "${MANIFEST_DIR}/${APACHE_APP}.manifest" ]; then
	APACHE_MODULES_MANIFEST="${MANIFEST_DIR}/${APACHE_APP}.manifest"
fi

if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
	[ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ] || die "Both --ssl-cert and --ssl-key must be provided together"
	[ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
	[ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
fi

PHP_FASTCGI_TARGET=""
if [ "${APACHE_APP}" != "static" ]; then
	if [ -z "${PHP_SOCKET}" ]; then
		for SOCK in /run/php/php[0-9]*-fpm.sock /run/php/php-fpm.sock; do
			[ -S "${SOCK}" ] && { PHP_SOCKET="${SOCK}"; break; }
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
}

render_template() {
	SRC_TPL="$1"; DEST_CONF="$2"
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


"${GETENT}" group "${APACHE_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${APACHE_USER}"
"${ID:-id}" "${APACHE_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${APACHE_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${APACHE_USER}"
"${MKDIR:-mkdir}" -p "${WEBROOT}" "${LOGDIR}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/snippets" /run/apache2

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

log "Configuring Apache vhost and modules (app: ${APACHE_APP}, domain: ${PRIMARY_SERVER_NAME})"
render_template "${TEMPLATE_DIR}/apache2.conf.tpl" "${CONFIGDIR}/apache2.conf"
"${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

if [ "${APACHE_APP}" = "reverseproxy" ]; then

	if [ "${DRIVER}" != "source" ] && command -v a2enmod >/dev/null 2>&1; then
		a2enmod -q proxy proxy_http proxy_balancer lbmethod_byrequests headers >/dev/null 2>&1 || true
	fi
	
	: > "${CONFIGDIR}/snippets/upstream-webservers.conf"
	: > "${CONFIGDIR}/snippets/proxy-access.conf"
	: > "${CONFIGDIR}/snippets/asset-redirects.conf"

	ROUTE_IDX=1
	if [ -d "${HOME}/runtime/webserverips" ]; then
		for IP_FILE in "${HOME}/runtime/webserverips"/*; do
			[ -f "${IP_FILE}" ] || continue
			WS_IP="$(basename "${IP_FILE}")"
			"${PRINTF:-printf}" '    BalancerMember "https://%s:443" route=%s\n' "${WS_IP}" "${ROUTE_IDX}" >> "${CONFIGDIR}/snippets/upstream-webservers.conf"
			ROUTE_IDX=$((ROUTE_IDX + 1))
		done
	fi
fi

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

"${CHOWN:-chown}" -R "${APACHE_USER}:${APACHE_USER}" "${WEBROOT}" "${LOGDIR}" /run/apache2
"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/snippets"
"${CHMOD:-chmod}" 644 "${CONFIGDIR}/apache2.conf" "${CONFIGDIR}"/sites-enabled/*.conf "${CONFIGDIR}"/snippets/*.conf

driver_register_services
"${SYSTEMCTL:-systemctl}" daemon-reload
"${RUN_SERVICE_COMMAND}" apache2 enable || die "Failed to enable apache2 service."

if command -v apache2ctl >/dev/null 2>&1; then
	apache2ctl -t || die "Apache configuration test failed"
else
	"${APACHE_BIN}" -f "${CONFIGDIR}/apache2.conf" -t || die "Apache configuration test failed"
fi

if ! "${RUN_SERVICE_COMMAND}" apache2 restart; then
	"${JOURNALCTL}" -u apache2.service -n 50 --no-pager >&2 || true
	die "Apache failed to start."
fi

"${RUN_SERVICE_COMMAND}" apache2 is-active >/dev/null 2>&1 || die "apache2 service is not active."
"${PRINTF:-printf}" "Apache (%s / app: %s) ready on %s\n" "${DRIVER}" "${APACHE_APP}" "${LISTEN_DIRECTIVE}"
