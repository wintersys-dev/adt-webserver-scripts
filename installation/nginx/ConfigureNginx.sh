#!/bin/sh
#: Name:        ConfigureNginx.sh
#: Purpose:     Renders Nginx server block, SSL, PHP-FPM & reverse proxy routing, then activates nginx.
#:              Safe to run on both fresh builds and golden snapshot deployments.
#: Author:      Peter Winter
#: Date:        31/12/2026
#: Version:     3.2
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
NGINX_APP="joomla"
PHP_SOCKET=""
PHP_FASTCGI_TARGET=""
NGINX_PORT=80
BIND_ADDRESS="0.0.0.0"
NGINX_USER="www-data"
SERVER_NAME="_"
SSL_CERT=""
SSL_KEY=""
NGINX_FLAVOR="nginx"
NGINX_BRANCH="mainline"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
MANIFEST_DIR="${MANIFEST_DIR:-${SCRIPT_DIR}/manifests}"
APP_DIR="${APP_DIR:-${SCRIPT_DIR}/apps}"
NGINX_MODULES_MANIFEST="${NGINX_MODULES_MANIFEST:-${MANIFEST_DIR}/modules.manifest}"
UNIT="/etc/systemd/system/nginx.service"

NGINX_BIN="/usr/sbin/nginx"
CONFIGDIR="/etc/nginx"
LOGDIR="/var/log/nginx"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--driver)                  DRIVER="$2"; shift 2 ;;
		--webroot)                 WEBROOT="$2"; shift 2 ;;
		--app)                     NGINX_APP="$2"; shift 2 ;;
		--php-socket|--php-listen) PHP_SOCKET="$2"; shift 2 ;;
		--port)                    NGINX_PORT="$2"; shift 2 ;;
		--bind-address)            BIND_ADDRESS="$2"; shift 2 ;;
		--user)                    NGINX_USER="$2"; shift 2 ;;
		--server-name)             SERVER_NAME="$2"; shift 2 ;;
		--ssl-cert)                SSL_CERT="$2"; shift 2 ;;
		--ssl-key)                 SSL_KEY="$2"; shift 2 ;;
		*)                         shift 1 ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -x "${NGINX_BIN}" ] || die "Nginx binary not found at ${NGINX_BIN} — run InstallNginx.sh first."
[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"

DRIVER_FILE="${DRIVER_DIR}/${DRIVER}.sh"
[ -r "${DRIVER_FILE}" ] || die "Driver file not found: ${DRIVER_FILE}"
. "${DRIVER_FILE}"

APP_TEMPLATE="${APP_DIR}/${NGINX_APP}.conf"
[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${NGINX_APP}"

if [ -r "${MANIFEST_DIR}/${NGINX_APP}.manifest" ]; then
	NGINX_MODULES_MANIFEST="${MANIFEST_DIR}/${NGINX_APP}.manifest"
fi

if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
	[ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ] || die "Both --ssl-cert and --ssl-key must be provided together"
	[ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
	[ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
fi

PHP_FASTCGI_TARGET=""
if [ "${NGINX_APP}" != "static" ]; then
	if [ -z "${PHP_SOCKET}" ]; then
		for SOCK in /run/php/php[0-9]*-fpm.sock /run/php/php-fpm.sock; do
			[ -S "${SOCK}" ] && { PHP_SOCKET="${SOCK}"; break; }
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
resolve_auto_sizing() {
	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null || true)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024
	CPU_WORKERS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
	[ -n "${CPU_WORKERS}" ] && [ "${CPU_WORKERS}" -gt 0 ] || CPU_WORKERS=1

	WORKER_CONNECTIONS=$((TOTAL_MB * 2))
	[ "${WORKER_CONNECTIONS}" -lt 1024 ] && WORKER_CONNECTIONS=1024
	[ "${WORKER_CONNECTIONS}" -gt 16384 ] && WORKER_CONNECTIONS=16384

	WORKER_RLIMIT_NOFILE=$((WORKER_CONNECTIONS * 4))
	OPEN_FILE_CACHE_MAX=$((WORKER_CONNECTIONS * 2))

	if [ "${TOTAL_MB}" -ge 4096 ]; then
		FASTCGI_BUFFERS="16 16k"
	elif [ "${TOTAL_MB}" -ge 2048 ]; then
		FASTCGI_BUFFERS="8 16k"
	else
		FASTCGI_BUFFERS="8 8k"
	fi
}

render_template() {
	SRC_TPL="$1"; DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__NGINX_USER__${SEP}${NGINX_USER}${SEP}g" \
		-e "s${SEP}__CPU_WORKERS__${SEP}${CPU_WORKERS}${SEP}g" \
		-e "s${SEP}__WORKER_RLIMIT_NOFILE__${SEP}${WORKER_RLIMIT_NOFILE}${SEP}g" \
		-e "s${SEP}__WORKER_CONNECTIONS__${SEP}${WORKER_CONNECTIONS}${SEP}g" \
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

"${GETENT}" group "${NGINX_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${NGINX_USER}"
"${ID:-id}" "${NGINX_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${NGINX_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${NGINX_USER}"
"${MKDIR:-mkdir}" -p "${WEBROOT}" "${LOGDIR}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets" /run/nginx

resolve_auto_sizing

[ "${BIND_ADDRESS}" = "0.0.0.0" ] && LISTEN_DIRECTIVE="${NGINX_PORT}" || LISTEN_DIRECTIVE="${BIND_ADDRESS}:${NGINX_PORT}"
[ "${BIND_ADDRESS}" = "0.0.0.0" ] && SSL_TCP_LISTEN="443 ssl" || SSL_TCP_LISTEN="${BIND_ADDRESS}:443 ssl"
[ "${BIND_ADDRESS}" = "0.0.0.0" ] && SSL_UDP_LISTEN="443 quic reuseport" || SSL_UDP_LISTEN="${BIND_ADDRESS}:443 quic reuseport"

log "Configuring Nginx vhost and modules (app: ${NGINX_APP}, server_name: ${SERVER_NAME})"
[ -r "${TEMPLATE_DIR}/nginx.conf.tpl" ] && render_template "${TEMPLATE_DIR}/nginx.conf.tpl" "${CONFIGDIR}/nginx.conf"
[ -r "${TEMPLATE_DIR}/ssl-hardened.conf" ] && "${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
[ -r "${TEMPLATE_DIR}/ssl-quic-hardened.conf" ] && "${CP:-cp}" "${TEMPLATE_DIR}/ssl-quic-hardened.conf" "${CONFIGDIR}/snippets/ssl-quic-hardened.conf"
render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"


"${RM:-rm}" -f "${CONFIGDIR}"/conf.d/*.conf "${CONFIGDIR}"/sites-enabled/*.conf

[ -r "${TEMPLATE_DIR}/ssl-hardened.conf" ] && "${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
[ -r "${TEMPLATE_DIR}/ssl-quic-hardened.conf" ] && "${CP:-cp}" "${TEMPLATE_DIR}/ssl-quic-hardened.conf" "${CONFIGDIR}/snippets/ssl-quic-hardened.conf"

if [ "${NGINX_APP}" = "reverseproxy" ]; then
	: > "${CONFIGDIR}/snippets/upstream-webservers.conf"
	: > "${CONFIGDIR}/snippets/proxy-access.conf"
	: > "${CONFIGDIR}/snippets/asset-redirects.conf"

	if [ -d "${HOME}/runtime/webserverips" ]; then
		for IP_FILE in "${HOME}/runtime/webserverips"/*; do
			[ -f "${IP_FILE}" ] || continue
			WS_IP="$(basename "${IP_FILE}")"
			"${PRINTF:-printf}" '    server %s:443 max_fails=3 fail_timeout=30s;\n' "${WS_IP}" >> "${CONFIGDIR}/snippets/upstream-webservers.conf"
		done
	fi

	# Nginx requires at least one server entry in an upstream block to pass nginx -t
	if [ ! -s "${CONFIGDIR}/snippets/upstream-webservers.conf" ]; then
		"${PRINTF:-printf}" '    server 127.0.0.1:443 down;\n' >> "${CONFIGDIR}/snippets/upstream-webservers.conf"
	fi

	"${CAT:-cat}" > "${CONFIGDIR}/conf.d/upstream-webservers.conf" <<EOF
upstream webservers_https {
    ip_hash;
    include ${CONFIGDIR}/snippets/upstream-webservers.conf;
}
EOF
fi

if [ -n "${SSL_CERT}" ] && [ -r "${TEMPLATE_DIR}/vhost-https.conf.tpl" ]; then
	render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/conf.d/default.conf"
elif [ -r "${TEMPLATE_DIR}/vhost-http.conf.tpl" ]; then
	render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/conf.d/default.conf"
fi


if [ ! -f "${WEBROOT}/index.html" ] && [ ! -f "${WEBROOT}/index.php" ]; then
	"${PRINTF:-printf}" '<h1>It works! (nginx / %s / %s)</h1>\n' "${DRIVER}" "${NGINX_APP}" > "${WEBROOT}/index.html"
fi

"${CHOWN:-chown}" -R "${NGINX_USER}:${NGINX_USER}" "${WEBROOT}" "${LOGDIR}" /run/nginx
"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets"
"${CHMOD:-chmod}" 644 "${CONFIGDIR}/nginx.conf"
"${FIND:-find}" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/conf.d" "${CONFIGDIR}/snippets" -maxdepth 1 -name '*.conf' -exec "${CHMOD:-chmod}" 644 {} +

"${SYSTEMCTL:-systemctl}" unmask nginx.service >/dev/null 2>&1 || true
driver_configure_backend
driver_register_services
"${SYSTEMCTL:-systemctl}" daemon-reload
"${RUN_SERVICE_COMMAND}" nginx enable || die "Failed to enable nginx service."

"${NGINX_BIN}" -t || die "Nginx configuration test failed"
if ! "${RUN_SERVICE_COMMAND}" nginx restart; then
	"${JOURNALCTL}" -u nginx.service -n 50 --no-pager >&2 || true
	die "Nginx failed to start."
fi

"${RUN_SERVICE_COMMAND}" nginx is-active >/dev/null 2>&1 || die "nginx service is not active."
"${PRINTF:-printf}" "Nginx (%s / app: %s) ready on %s\n" "${DRIVER}" "${NGINX_APP}" "${LISTEN_DIRECTIVE}"


