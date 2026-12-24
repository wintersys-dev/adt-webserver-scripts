#!/bin/sh
#: Name:        InstallNginx.sh
#: Purpose:     Modular NGINX & freenginx pluggable installer orchestrator
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.4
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



DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/nginx/drivers}"
APP_DIR="${APP_DIR:-${HOME}/installation/nginx/apps}"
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
  --flavour FLAVOR         nginx or freenginx (default: nginx)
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
EOF
}

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }
validate_arguments() {
        while [ "$#" -gt 0 ]
        do
                case "$1" in
                        --flavour)       [ "$#" -ge 2 ] || die "Missing flavour"; NGINX_FLAVOR="$2"; shift 2 ;;
                        --driver)       [ "$#" -ge 2 ] || die "Missing driver"; DRIVER="$2"; shift 2 ;;
                        --webroot)      [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
                        --app)          [ "$#" -ge 2 ] || die "Missing app"; NGINX_APP="$2"; shift 2 ;;
                        --php-socket)   [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
                        --version)      [ "$#" -ge 2 ] || die "Missing version"; NGINX_VERSION="$2"; shift 2 ;;
                        --branch)       [ "$#" -ge 2 ] || die "Missing branch"; NGINX_BRANCH="$2"; shift 2 ;;
                        --port)         [ "$#" -ge 2 ] || die "Missing port"; NGINX_PORT="$2"; shift 2 ;;
                        --bind-address) [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
                        --user)         [ "$#" -ge 2 ] || die "Missing user"; NGINX_USER="$2"; shift 2 ;;
                        --server-name)  [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
                        --ssl-cert)     [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
                        --ssl-key)      [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
                        -h|--help)      usage; exit 0 ;;
                        *)              usage >&2; die "Unknown argument: $1" ;;
                esac
        done

        case "${NGINX_FLAVOR}" in nginx|freenginx) ;; *) die "Unsupported flavour: ${NGINX_FLAVOR}" ;; esac
        case "${DRIVER}" in nala|source) ;; *) die "Unsupported driver: ${DRIVER} (expected: nala, source)" ;; esac
        [ "${NGINX_FLAVOR}" = "freenginx" ] && [ "${DRIVER}" != "source" ] && die "freenginx requires explicit --driver source"
        case "${NGINX_BRANCH}" in mainline|stable) ;; *) die "Unsupported branch: ${NGINX_BRANCH}" ;; esac

        case "${NGINX_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${NGINX_APP}" ;; esac
        APP_TEMPLATE="${APP_DIR}/${NGINX_APP}.conf"
        [ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${NGINX_APP} (missing ${APP_TEMPLATE})"

        if [ -n "${NGINX_VERSION}" ]; then
                case "${NGINX_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${NGINX_VERSION}" ;; esac
        fi
        case "${NGINX_PORT}" in ""|*[!0-9]*|0*) die "Invalid port: ${NGINX_PORT}" ;; esac
        [ "${#NGINX_PORT}" -gt 5 ] || [ "${NGINX_PORT}" -gt 65535 ] && die "Port out of range"

        if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
                [ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
                [ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
        fi

        if [ "${NGINX_APP}" != "static" ] && [ -z "${PHP_SOCKET}" ]; then
                for SOCK in /run/php/php*-fpm.sock; do
                        [ -S "${SOCK}" ] && PHP_SOCKET="${SOCK}"
                done
                [ -n "${PHP_SOCKET}" ] || PHP_SOCKET="/run/php/php8.3-fpm.sock"
        fi
}

check_environment() {
        [ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
        ARCH="$("${UNAME}" -m)"
        case "${ARCH}" in x86_64|aarch64) ;; *) die "Unsupported architecture: ${ARCH}" ;; esac

        DRIVER_FILE="${DRIVER_DIR}/${DRIVER}.sh"
        [ -r "${DRIVER_FILE}" ] || die "Driver file not found: ${DRIVER_FILE}"

        REQUIRED_PACKAGES="$("${GREP:-grep}" '^#: Requires:' "${DRIVER_FILE}" 2>/dev/null | "${SED:-sed}" -e 's/^#: Requires:[[:space:]]*//' | "${TR:-tr}" '\n' ' ' || true)"
        if [ -n "${REQUIRED_PACKAGES}" ]; then
                NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
                [ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
                log "Installing prerequisites: ${REQUIRED_PACKAGES}"
                "${NALA_WRAPPER}" install -y ${REQUIRED_PACKAGES} || die "Prerequisite install failed"
        fi
        . "${DRIVER_FILE}"
}

check_dependencies() {
        for CMD in "${GREP:-grep}" "${AWK:-awk}" "${SED:-sed}" "${FIND:-find}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}" "${LN:-ln}" "${RM:-rm}" "${SYSTEMCTL:-systemctl}" "${GETENT}" "${ID:-id}" "${GROUPADD}" "${USERADD}" "${JOURNALCTL}" "${NPROC}"
        do
                command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
        done
        driver_check_dependencies
}

check_existing_installation() {
        log "Checking existing installations (flavour: ${NGINX_FLAVOR}, driver: ${DRIVER})"
        "${SYSTEMCTL:-systemctl}" is-active --quiet nginx.service 2>/dev/null && die "NGINX service already running."
        [ ! -f "${CONFIG_FILE}" ] || [ -L "${CONFIG_FILE}" ] || die "Existing config: ${CONFIG_FILE}"
        driver_check_existing
}

prepare_environment() {
        "${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"
        "${GETENT}" group "${NGINX_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${NGINX_USER}"
        "${ID:-id}" "${NGINX_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${NGINX_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${NGINX_USER}"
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

        BROTLI_BLOCK=""
        HEADERS_CLEAR_BLOCK=""
        "${NGINX_BIN}" -V 2>&1 | "${GREP:-grep}" -q "ngx_brotli" && BROTLI_BLOCK="
    brotli on;
    brotli_comp_level 5;
    brotli_types text/plain text/css text/xml application/json application/javascript application/xml+rss application/atom+xml image/svg+xml;"
        "${NGINX_BIN}" -V 2>&1 | "${GREP:-grep}" -q "headers-more" && HEADERS_CLEAR_BLOCK="
    more_clear_headers Server X-Powered-By X-AspNet-Version X-Runtime;"

        "${CAT:-cat}" > "${CONFIG_FILE}" <<EOF
user ${NGINX_USER};
worker_processes ${CPU_WORKERS};
pid /run/nginx.pid;
error_log ${LOGDIR}/error.log warn;

events {
    worker_connections 2048;
    multi_accept on;
    use epoll;
}

http {
    include       ${CONFIGDIR}/mime.types;
    default_type  application/octet-stream;
    log_format main '\$remote_addr - \$remote_user [\$time_local] "\$request" \$status \$body_bytes_sent "\$http_referer" "\$http_user_agent"';
    access_log ${LOGDIR}/access.log main;
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    server_tokens off;
${HEADERS_CLEAR_BLOCK}
    gzip on;
    gzip_vary on;
    gzip_proxied any;
    gzip_comp_level 5;
    gzip_types text/plain text/css text/xml application/json application/javascript application/xml+rss application/atom+xml image/svg+xml;
${BROTLI_BLOCK}
    include ${CONFIGDIR}/conf.d/*.conf;
}
EOF

        "${CAT:-cat}" > "${CONFIGDIR}/snippets/ssl-quic-hardened.conf" <<'EOF'
ssl_protocols TLSv1.3;
ssl_prefer_server_ciphers off;
ssl_conf_command Ciphersuites TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256;
ssl_ecdh_curve X25519:secp384r1;
ssl_session_timeout 1d;
ssl_session_cache shared:SSL_QUIC:20m;
ssl_session_tickets off;
ssl_early_data on;
http3 on;
quic_retry on;
quic_gso on;
EOF

        if "${NGINX_BIN}" -V 2>&1 | "${GREP:-grep}" -q "headers-more"; then
                "${CAT:-cat}" >> "${CONFIGDIR}/snippets/ssl-quic-hardened.conf" <<'EOF'
more_clear_headers Server X-Powered-By X-AspNet-Version X-Runtime;
more_set_headers "Alt-Svc: h3=\":443\"; ma=86400";
more_set_headers "Strict-Transport-Security: max-age=63072000; includeSubDomains";
more_set_headers "X-Frame-Options: SAMEORIGIN";
more_set_headers "X-Content-Type-Options: nosniff";
more_set_headers "Referrer-Policy: strict-origin-when-cross-origin";
more_set_headers "Permissions-Policy: camera=(), microphone=(), geolocation=(), payment=()";
EOF
        else
                "${CAT:-cat}" >> "${CONFIGDIR}/snippets/ssl-quic-hardened.conf" <<'EOF'
add_header Alt-Svc 'h3=":443"; ma=86400' always;
add_header Strict-Transport-Security "max-age=63072000; includeSubDomains" always;
add_header X-Frame-Options "SAMEORIGIN" always;
add_header X-Content-Type-Options "nosniff" always;
add_header Referrer-Policy "strict-origin-when-cross-origin" always;
add_header Permissions-Policy "camera=(), microphone=(), geolocation=(), payment=()" always;
EOF
        fi

        "${SED:-sed}" \
        -e "s|__PHP_SOCKET__|${PHP_SOCKET}|g" \
        -e "s|__WEBROOT__|${WEBROOT}|g" \
        "${APP_TEMPLATE}" > "${CONFIGDIR}/snippets/app-routes.conf"

        if [ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ]; then
                "${CAT:-cat}" > "${CONFIGDIR}/conf.d/default.conf" <<EOF
server {
    listen ${SSL_TCP_LISTEN};
    listen ${SSL_UDP_LISTEN};
    http2 on;
    server_name ${SERVER_NAME};
    root ${WEBROOT};
    ssl_certificate     ${SSL_CERT};
    ssl_certificate_key ${SSL_KEY};
    include ${CONFIGDIR}/snippets/ssl-quic-hardened.conf;
    if (\$ssl_early_data = "1") { set \$early_unsafe "\${request_method}"; }
    if (\$early_unsafe ~* "^(POST|PUT|DELETE|PATCH)$") { return 425; }
    include ${CONFIGDIR}/snippets/app-routes.conf;
    location = /nginx-health { access_log off; return 200 "OK\n"; }
}
EOF
        else
                "${CAT:-cat}" > "${CONFIGDIR}/conf.d/default.conf" <<EOF
server {
    listen ${LISTEN_DIRECTIVE};
    server_name ${SERVER_NAME};
    root ${WEBROOT};
    include ${CONFIGDIR}/snippets/app-routes.conf;
    location = /nginx-health { access_log off; return 200 "OK\n"; }
}
EOF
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
        "${SYSTEMCTL:-systemctl}" enable nginx.service || die "Failed to enable nginx service."
}

activate_services() {
        "${NGINX_BIN}" -t || die "Configuration syntax check failed."
        if ! "${SYSTEMCTL:-systemctl}" restart nginx.service; then
                "${JOURNALCTL}" -u nginx.service -n 50 --no-pager >&2 || true
                [ -f "${LOGDIR}/error.log" ] && "${CAT:-cat}" "${LOGDIR}/error.log" >&2
                die "${NGINX_FLAVOR} failed to start."
        fi
}

verify_installation() {
        "${NGINX_BIN}" -v
        "${SYSTEMCTL:-systemctl}" is-active --quiet nginx.service || die "nginx service is not active."
        "${PRINTF:-printf}" "%s (%s/%s) ready on %s:%s\n" "${NGINX_FLAVOR}" "${DRIVER}" "${NGINX_APP}" "${BIND_ADDRESS}" "${NGINX_PORT}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_dependencies; check_existing_installation
prepare_environment; driver_acquire_software; driver_install_software; configure_software
apply_permissions; register_services; activate_services; verify_installation


