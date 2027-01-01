#!/bin/sh
#: Name:        ConfigureLighttpd.sh
#: Purpose:     Renders Lighttpd vhost, SSL, PHP-FPM & reverse proxy routing, then activates lighttpd.
#:              Safe to run on both fresh builds and golden snapshot deployments.
#: Author:      Peter Winter
#: Date:        01/01/2027
#: Version:     3.4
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
LIGHTTPD_APP="joomla"
PHP_SOCKET=""
PHP_FASTCGI_TARGET=""
LIGHTTPD_PORT=80
BIND_ADDRESS="0.0.0.0"
LIGHTTPD_USER="www-data"
SERVER_NAME="_"
SSL_CERT=""
SSL_KEY=""

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"
TEMPLATE_DIR="${TEMPLATE_DIR:-${SCRIPT_DIR}/templates}"
MANIFEST_DIR="${MANIFEST_DIR:-${SCRIPT_DIR}/manifests}"
APP_DIR="${APP_DIR:-${SCRIPT_DIR}/apps}"
LIGHTTPD_MODULES_MANIFEST="${LIGHTTPD_MODULES_MANIFEST:-${MANIFEST_DIR}/cmake-build.manifest}"
LIGHTTPD_SERVER_MODULES="${LIGHTTPD_SERVER_MODULES:-${MANIFEST_DIR}/runtime-modules.manifest}"

UNIT="/etc/systemd/system/lighttpd.service"

LIGHTTPD_BIN="/usr/sbin/lighttpd"
CONFIGDIR="/etc/lighttpd"
LOGDIR="/var/log/lighttpd"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--driver)                  DRIVER="$2"; shift 2 ;;
		--webroot)                 WEBROOT="$2"; shift 2 ;;
		--app)                     LIGHTTPD_APP="$2"; shift 2 ;;
		--php-socket|--php-listen) PHP_SOCKET="$2"; shift 2 ;;
		--port)                    LIGHTTPD_PORT="$2"; shift 2 ;;
		--bind-address)            BIND_ADDRESS="$2"; shift 2 ;;
		--user)                    LIGHTTPD_USER="$2"; shift 2 ;;
		--server-name)             SERVER_NAME="$2"; shift 2 ;;
		--ssl-cert)                SSL_CERT="$2"; shift 2 ;;
		--ssl-key)                 SSL_KEY="$2"; shift 2 ;;
		*)                         shift 1 ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -x "${LIGHTTPD_BIN}" ] || die "Lighttpd binary not found at ${LIGHTTPD_BIN} — run InstallLighttpd.sh first."
[ -x "${RUN_SERVICE_COMMAND}" ] || die "Missing service helper: ${RUN_SERVICE_COMMAND}"

DRIVER_FILE="${DRIVER_DIR}/${DRIVER}.sh"
[ -r "${DRIVER_FILE}" ] || die "Driver file not found: ${DRIVER_FILE}"
. "${DRIVER_FILE}"

APP_TEMPLATE="${APP_DIR}/${LIGHTTPD_APP}.conf"
[ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${LIGHTTPD_APP}"

if [ -r "${MANIFEST_DIR}/${LIGHTTPD_APP}.manifest" ]; then
	LIGHTTPD_MODULES_MANIFEST="${MANIFEST_DIR}/${LIGHTTPD_APP}.manifest"
fi

if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
	[ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ] || die "Both --ssl-cert and --ssl-key must be provided together"
	[ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
	[ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
fi

PHP_FASTCGI_TARGET=""
if [ "${LIGHTTPD_APP}" != "static" ]; then
	if [ -z "${PHP_SOCKET}" ]; then
		for SOCK in /run/php/php[0-9]*-fpm.sock /run/php/php-fpm.sock; do
			[ -S "${SOCK}" ] && { PHP_SOCKET="${SOCK}"; break; }
		done
		[ -n "${PHP_SOCKET}" ] || PHP_SOCKET="/run/php/php-fpm.sock"
	fi
	case "${PHP_SOCKET}" in
		/*)     PHP_FASTCGI_TARGET="\"socket\" => \"${PHP_SOCKET}\"" ;;
		*:*)    PHP_HOST="${PHP_SOCKET%:*}"; PHP_PORT="${PHP_SOCKET#*:}"; PHP_FASTCGI_TARGET="\"host\" => \"${PHP_HOST}\", \"port\" => ${PHP_PORT}" ;;
		[0-9]*) PHP_FASTCGI_TARGET="\"host\" => \"127.0.0.1\", \"port\" => ${PHP_SOCKET}" ;;
		*)      die "Invalid PHP FastCGI target: ${PHP_SOCKET}" ;;
	esac
fi

resolve_auto_sizing() {
	TOTAL_MB="$("${AWK:-awk}" '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo 2>/dev/null || true)"
	[ -n "${TOTAL_MB}" ] && [ "${TOTAL_MB}" -gt 0 ] || TOTAL_MB=1024
	CPU_CORES="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
	[ -n "${CPU_CORES}" ] && [ "${CPU_CORES}" -gt 0 ] || CPU_CORES=1

	LIGHTTPD_MAX_CONNECTIONS=$((TOTAL_MB * 2))
	[ "${LIGHTTPD_MAX_CONNECTIONS}" -lt 1024 ] && LIGHTTPD_MAX_CONNECTIONS=1024
	[ "${LIGHTTPD_MAX_CONNECTIONS}" -gt 16384 ] && LIGHTTPD_MAX_CONNECTIONS=16384

	LIGHTTPD_MAX_FDS=$((LIGHTTPD_MAX_CONNECTIONS * 2))
	LIGHTTPD_MAX_WORKERS="${CPU_CORES}"
	if [ "${LIGHTTPD_MAX_WORKERS}" -gt 8 ]; then
		LIGHTTPD_MAX_WORKERS=8
	fi
}
render_template() {
	SRC_TPL="$1"; DEST_CONF="$2"
	SEP="$("${PRINTF:-printf}" '\001')"
	"${SED:-sed}" \
		-e "s${SEP}__LIGHTTPD_USER__${SEP}${LIGHTTPD_USER}${SEP}g" \
		-e "s${SEP}__LOGDIR__${SEP}${LOGDIR}${SEP}g" \
		-e "s${SEP}__CONFIGDIR__${SEP}${CONFIGDIR}${SEP}g" \
		-e "s${SEP}__PORT__${SEP}${LIGHTTPD_PORT}${SEP}g" \
		-e "s${SEP}__BIND_LINE__${SEP}${BIND_LINE}${SEP}g" \
		-e "s${SEP}__SERVER_NAME_LINE__${SEP}${SERVER_NAME_LINE}${SEP}g" \
		-e "s${SEP}__LIGHTTPD_MAX_FDS__${SEP}${LIGHTTPD_MAX_FDS}${SEP}g" \
		-e "s${SEP}__LIGHTTPD_MAX_CONNECTIONS__${SEP}${LIGHTTPD_MAX_CONNECTIONS}${SEP}g" \
		-e "s${SEP}__LIGHTTPD_MAX_WORKERS__${SEP}${LIGHTTPD_MAX_WORKERS}${SEP}g" \
		-e "s${SEP}__HOST_CONDITION__${SEP}${HOST_CONDITION}${SEP}g" \
		-e "s${SEP}__WEBROOT__${SEP}${WEBROOT}${SEP}g" \
		-e "s${SEP}__SSL_CERT__${SEP}${SSL_CERT}${SEP}g" \
		-e "s${SEP}__SSL_KEY__${SEP}${SSL_KEY}${SEP}g" \
		-e "s${SEP}__PHP_SOCKET__${SEP}${PHP_SOCKET}${SEP}g" \
		-e "s${SEP}__PHP_FASTCGI_TARGET__${SEP}${PHP_FASTCGI_TARGET}${SEP}g" \
		"${SRC_TPL}" > "${DEST_CONF}"
}

"${GETENT}" group "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${LIGHTTPD_USER}"
"${ID:-id}" "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${LIGHTTPD_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${LIGHTTPD_USER}"
"${MKDIR:-mkdir}" -p "${WEBROOT}" "${LOGDIR}" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets" /run/lighttpd /var/cache/lighttpd/uploads /var/cache/lighttpd/compress

resolve_auto_sizing

if [ "${BIND_ADDRESS}" = "0.0.0.0" ]; then
	BIND_LINE='# server.bind = "0.0.0.0"'
else
	BIND_LINE="server.bind = \"${BIND_ADDRESS}\""
fi

if [ "${SERVER_NAME}" = "_" ]; then
	SERVER_NAME_LINE='# server.name = "localhost"'
	HOST_CONDITION='=~ ".*"'
else
	PRIMARY_SERVER_NAME="$("${PRINTF:-printf}" '%s' "${SERVER_NAME}" | "${AWK:-awk}" '{print $1}')"
	SERVER_NAME_LINE="server.name = \"${PRIMARY_SERVER_NAME}\""
	ESCAPED_HOSTS="$("${PRINTF:-printf}" '%s' "${SERVER_NAME}" | "${SED:-sed}" -e 's/\./\\./g' -e 's/[[:space:]]\{1,\}/|/g')"
	HOST_CONDITION="=~ \"^(${ESCAPED_HOSTS}|localhost|127\\.0\\.0\\.1|10\\.[0-9.]+|172\\.(1[6-9]|2[0-9]|3[0-1])\\.[0-9.]+|192\\.168\\.[0-9.]+)(:.*)?\$\""
fi

log "Configuring Lighttpd vhost and modules (app: ${LIGHTTPD_APP}, server_name: ${SERVER_NAME})"
{
	"${PRINTF:-printf}" 'server.modules = (\n'
	if [ -r "${LIGHTTPD_SERVER_MODULES}" ]; then
		while IFS= read -r MOD || [ -n "${MOD}" ]; do
			MOD="$("${PRINTF:-printf}" '%s' "${MOD}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
			[ -n "${MOD}" ] || continue
			"${PRINTF:-printf}" '    "%s",\n' "${MOD}"
		done < "${LIGHTTPD_SERVER_MODULES}"
	else
		for MOD in mod_indexfile mod_access mod_alias mod_redirect mod_rewrite mod_setenv mod_fastcgi mod_proxy mod_openssl mod_deflate mod_expire mod_accesslog mod_dirlisting mod_staticfile; do
			"${PRINTF:-printf}" '    "%s",\n' "${MOD}"
		done
	fi
	"${PRINTF:-printf}" ')\n'
} > "${CONFIGDIR}/snippets/modules.conf"

[ -r "${TEMPLATE_DIR}/ssl-hardened.conf" ] && "${CP:-cp}" "${TEMPLATE_DIR}/ssl-hardened.conf" "${CONFIGDIR}/snippets/ssl-hardened.conf"
[ -r "${TEMPLATE_DIR}/lighttpd.conf.tpl" ] && render_template "${TEMPLATE_DIR}/lighttpd.conf.tpl" "${CONFIGDIR}/lighttpd.conf"

"${RM:-rm}" -f "${CONFIGDIR}"/conf-enabled/*.conf


if [ "${LIGHTTPD_APP}" = "reverseproxy" ]; then
	: > "${CONFIGDIR}/snippets/proxy-access.conf"
	: > "${CONFIGDIR}/snippets/asset-redirects.conf"
	"${MKDIR:-mkdir}" -p /etc/stunnel /run/stunnel4

	"${PRINTF:-printf}" 'foreground = yes\n\n[placeholder]\nclient = yes\naccept = 127.0.0.1:65534\nconnect = 127.0.0.1:65535\n' > /etc/stunnel/lighttpd-upstreams.conf
	"${PRINTF:-printf}" 'proxy.server = ( "" => (\n        ( "host" => "127.0.0.1", "port" => 65535 ),\n) )\n' > "${CONFIGDIR}/snippets/upstream-webservers.conf"

	"${RUN_SERVICE_COMMAND}" stunnel@lighttpd-upstreams enable >/dev/null 2>&1 || true
	"${RUN_SERVICE_COMMAND}" stunnel@lighttpd-upstreams restart >/dev/null 2>&1 || true
fi



#if [ "${LIGHTTPD_APP}" = "reverseproxy" ]; then
#	: > "${CONFIGDIR}/snippets/proxy-access.conf"
#	: > "${CONFIGDIR}/snippets/asset-redirects.conf"
#
#	{
#		"${PRINTF:-printf}" 'proxy.server = ( "" => (\n'#
#		HAS_UPSTREAM=0
#		if [ -d "${HOME}/runtime/webserverips" ]; then
#			for IP_FILE in "${HOME}/runtime/webserverips"/*; do
#				[ -f "${IP_FILE}" ] || continue
#				WS_IP="$(basename "${IP_FILE}")"
#				case "${WS_IP}" in
#					""|127.0.0.1) continue ;;
#				esac
#				"${PRINTF:-printf}" '        ( "host" => "%s", "port" => 443, "ssl.engine" => "enable", "ssl.verify" => "disable" ),\n' "${WS_IP}"
#				HAS_UPSTREAM=1
#			done
#		fi
#		if [ "${HAS_UPSTREAM}" -eq 0 ]; then
#			"${PRINTF:-printf}" '        ( "host" => "127.0.0.1", "port" => 443, "ssl.engine" => "enable", "ssl.verify" => "disable" ),\n'
#		fi
#		"${PRINTF:-printf}" ') )\n'
#	} > "${CONFIGDIR}/snippets/upstream-webservers.conf"
#fi

render_template "${APP_TEMPLATE}" "${CONFIGDIR}/snippets/app-routes.conf"

if [ -n "${SSL_CERT}" ] && [ -r "${TEMPLATE_DIR}/vhost-https.conf.tpl" ]; then
	render_template "${TEMPLATE_DIR}/vhost-https.conf.tpl" "${CONFIGDIR}/conf-enabled/10-ssl.conf"
elif [ -r "${TEMPLATE_DIR}/vhost-http.conf.tpl" ]; then
	render_template "${TEMPLATE_DIR}/vhost-http.conf.tpl" "${CONFIGDIR}/conf-enabled/10-http.conf"
fi

if [ ! -f "${WEBROOT}/index.html" ] && [ ! -f "${WEBROOT}/index.php" ]; then
	"${PRINTF:-printf}" '<h1>It works! (lighttpd / %s / %s)</h1>\n' "${DRIVER}" "${LIGHTTPD_APP}" > "${WEBROOT}/index.html"
fi

"${CHOWN:-chown}" -R "${LIGHTTPD_USER}:${LIGHTTPD_USER}" "${WEBROOT}" "${LOGDIR}" /run/lighttpd /var/cache/lighttpd
"${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
"${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets"
"${CHMOD:-chmod}" 644 "${CONFIGDIR}/lighttpd.conf"
"${FIND:-find}" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets" -maxdepth 1 -name '*.conf' -exec "${CHMOD:-chmod}" 644 {} +

"${SYSTEMCTL:-systemctl}" unmask lighttpd.service >/dev/null 2>&1 || true
driver_register_services
"${SYSTEMCTL:-systemctl}" daemon-reload
"${RUN_SERVICE_COMMAND}" lighttpd enable || die "Failed to enable lighttpd service."

"${LIGHTTPD_BIN}" -t -f "${CONFIGDIR}/lighttpd.conf" || die "Lighttpd configuration test failed"
if ! "${RUN_SERVICE_COMMAND}" lighttpd restart; then
	"${JOURNALCTL}" -u lighttpd.service -n 50 --no-pager >&2 || true
	die "Lighttpd failed to start."
fi

"${RUN_SERVICE_COMMAND}" lighttpd is-active >/dev/null 2>&1 || die "lighttpd service is not active."
"${PRINTF:-printf}" "Lighttpd (%s / app: %s) ready on %s:%s\n" "${DRIVER}" "${LIGHTTPD_APP}" "${BIND_ADDRESS}" "${LIGHTTPD_PORT}"

