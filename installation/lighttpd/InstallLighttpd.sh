#!/bin/sh
#: Name:        InstallLighttpd.sh
#: Purpose:     Modular Lighttpd pluggable installer orchestrator
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.0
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

DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/lighttpd/drivers}"
APP_DIR="${APP_DIR:-${HOME}/installation/lighttpd/apps}"
WEBROOT="/var/www/html"
LOGDIR="/var/log/lighttpd"
CONFIGDIR="/etc/lighttpd"
CONFIG_FILE="${CONFIGDIR}/lighttpd.conf"
UNIT="/etc/systemd/system/lighttpd.service"
TMP="/var/tmp/lighttpd-install-$$"
LIGHTTPD_BIN="/usr/sbin/lighttpd"

usage() {
        "${CAT:-cat}" <<EOF
Usage: $0 [--driver nala|source] [--version VERSION] [--app NAME] [OPTIONS]
  --driver DRIVER         nala or source (default: nala)
  --version VERSION       Lighttpd version (required for source, e.g. 1.4.77)
  --app NAME              App template in apps/ (static, joomla, wordpress, drupal, moodle)
  --php-socket PATH       PHP-FPM Unix socket (auto-detected if omitted for PHP apps)
  --webroot PATH          server.document-root directory (default: /var/www/html)
  --port PORT             HTTP port (default: 80)
  --bind-address ADDRESS  Listen address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      Vhost hostname(s) (default: _)
  --ssl-cert PATH         TLS fullchain cert (enables HTTPS on port 443)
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
                        --driver)       [ "$#" -ge 2 ] || die "Missing driver"; DRIVER="$2"; shift 2 ;;
                        --version)      [ "$#" -ge 2 ] || die "Missing version"; LIGHTTPD_VERSION="$2"; shift 2 ;;
                        --app)          [ "$#" -ge 2 ] || die "Missing app"; LIGHTTPD_APP="$2"; shift 2 ;;
                        --php-socket)   [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
                        --webroot)      [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
                        --port)         [ "$#" -ge 2 ] || die "Missing port"; LIGHTTPD_PORT="$2"; shift 2 ;;
                        --bind-address) [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
                        --user)         [ "$#" -ge 2 ] || die "Missing user"; LIGHTTPD_USER="$2"; shift 2 ;;
                        --server-name)  [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
                        --ssl-cert)     [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
                        --ssl-key)      [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
                        -h|--help)      usage; exit 0 ;;
                        *)              usage >&2; die "Unknown argument: $1" ;;
                esac
        done

        case "${DRIVER}" in nala|source) ;; *) die "Unsupported driver: ${DRIVER}" ;; esac
        case "${LIGHTTPD_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${LIGHTTPD_APP}" ;; esac

        APP_TEMPLATE="${APP_DIR}/${LIGHTTPD_APP}.conf"
        [ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${LIGHTTPD_APP} (missing ${APP_TEMPLATE})"

        if [ -n "${LIGHTTPD_VERSION}" ]; then
                case "${LIGHTTPD_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${LIGHTTPD_VERSION}" ;; esac
        fi
        case "${LIGHTTPD_PORT}" in ""|*[!0-9]*|0*) die "Invalid port: ${LIGHTTPD_PORT}" ;; esac
        [ "${#LIGHTTPD_PORT}" -gt 5 ] || [ "${LIGHTTPD_PORT}" -gt 65535 ] && die "Port out of range"

        if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
                [ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
                [ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
        fi

        if [ "${LIGHTTPD_APP}" != "static" ] && [ -z "${PHP_SOCKET}" ]; then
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
        for CMD in "${GREP:-grep}" "${AWK:-awk}" "${SED:-sed}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}" "${LN:-ln}" "${RM:-rm}" "${SYSTEMCTL:-systemctl}" "${GETENT}" "${ID:-id}" "${GROUPADD}" "${USERADD}" "${JOURNALCTL}"
        do
                command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
        done
        driver_check_dependencies
}

check_existing_installation() {
        log "Checking existing installations (driver: ${DRIVER})"
        "${SYSTEMCTL:-systemctl}" is-active --quiet lighttpd.service 2>/dev/null && die "Lighttpd service already running."
        driver_check_existing
}

prepare_environment() {
        "${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"
        "${GETENT}" group "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${LIGHTTPD_USER}"
        "${ID:-id}" "${LIGHTTPD_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${LIGHTTPD_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${LIGHTTPD_USER}"
}
configure_software() {
        log "Writing shared Lighttpd configuration (app: ${LIGHTTPD_APP})"
        "${MKDIR:-mkdir}" -p "${CONFIGDIR}/conf-available" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/snippets" "${WEBROOT}" "${LOGDIR}" /var/cache/lighttpd/uploads

        "${SED:-sed}" \
                -e "s|__PHP_SOCKET__|${PHP_SOCKET}|g" \
                -e "s|__WEBROOT__|${WEBROOT}|g" \
                "${APP_TEMPLATE}" > "${CONFIGDIR}/snippets/app-routes.conf"

        if [ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ]; then
                PORT_BLOCK="server.bind = \"${BIND_ADDRESS}\"
server.port = 443
ssl.engine = \"enable\"
ssl.pemfile = \"${SSL_CERT}\"
ssl.privkey = \"${SSL_KEY}\"
ssl.openssl.ssl-conf-cmd = (
    \"Protocol\" => \"-ALL, TLSv1.3\",
    \"Ciphersuites\" => \"TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256\",
    \"Curves\" => \"X25519:secp384r1\",
    \"Options\" => \"-SessionTicket\"
)
setenv.add-response-header += (
    \"Strict-Transport-Security\" => \"max-age=63072000; includeSubDomains\",
    \"X-Frame-Options\" => \"SAMEORIGIN\",
    \"X-Content-Type-Options\" => \"nosniff\",
    \"Referrer-Policy\" => \"strict-origin-when-cross-origin\",
    \"Permissions-Policy\" => \"camera=(), microphone=(), geolocation=(), payment=()\"
)"
        else
                PORT_BLOCK="server.bind = \"${BIND_ADDRESS}\"
server.port = ${LIGHTTPD_PORT}"
        fi

        "${CAT:-cat}" > "${CONFIG_FILE}" <<EOF
server.modules = (
    "mod_indexfile",
    "mod_access",
    "mod_alias",
    "mod_redirect",
    "mod_rewrite",
    "mod_setenv",
    "mod_fastcgi",
    "mod_openssl",
    "mod_deflate",
    "mod_expire",
    "mod_staticfile",
    "mod_accesslog"
)

server.document-root        = "${WEBROOT}"
server.upload-dirs          = ( "/var/cache/lighttpd/uploads" )
server.errorlog             = "${LOGDIR}/error.log"
accesslog.filename          = "${LOGDIR}/access.log"
server.pid-file             = "/run/lighttpd.pid"
server.username             = "${LIGHTTPD_USER}"
server.groupname            = "${LIGHTTPD_USER}"
server.tag                  = "lighttpd"
server.follow-symlink       = "enable"
dir-listing.activate        = "disable"

${PORT_BLOCK}

index-file.names            = ( "index.php", "index.html", "index.htm" )
url.access-deny             = ( "~", ".inc", ".git", ".env", ".htaccess" )
static-file.exclude-extensions = ( ".php", ".pl", ".fcgi" )

deflate.cache-dir           = "/var/cache/lighttpd/compress"
deflate.mimetypes           = ( "text/plain", "text/html", "text/css", "text/xml", "application/json", "application/javascript", "image/svg+xml" )

include "/etc/lighttpd/conf.d/mime.conf"
include "${CONFIGDIR}/snippets/app-routes.conf"
EOF

        "${MKDIR:-mkdir}" -p /etc/lighttpd/conf.d /var/cache/lighttpd/compress
        if [ ! -f /etc/lighttpd/conf.d/mime.conf ]; then
                "${CAT:-cat}" > /etc/lighttpd/conf.d/mime.conf <<'EOF'
mimetype.assign = (
    ".html" => "text/html",
    ".htm"  => "text/html",
    ".css"  => "text/css",
    ".js"   => "application/javascript",
    ".json" => "application/json",
    ".xml"  => "application/xml",
    ".png"  => "image/png",
    ".jpg"  => "image/jpeg",
    ".jpeg" => "image/jpeg",
    ".gif"  => "image/gif",
    ".webp" => "image/webp",
    ".svg"  => "image/svg+xml",
    ".ico"  => "image/x-icon",
    ".woff" => "font/woff",
    ".woff2"=> "font/woff2"
)
EOF
        fi

        [ -f "${WEBROOT}/index.html" ] || "${PRINTF:-printf}" '<h1>Lighttpd Ready</h1>\n' > "${WEBROOT}/index.html"
        driver_configure_backend
}

apply_permissions() {
        "${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
        "${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/snippets"
        "${CHMOD:-chmod}" 644 "${CONFIG_FILE}" "${CONFIGDIR}/snippets/app-routes.conf"
        "${CHOWN:-chown}" -R "${LIGHTTPD_USER}:${LIGHTTPD_USER}" "${LOGDIR}" /var/cache/lighttpd "${WEBROOT}"
        "${CHMOD:-chmod}" 750 "${LOGDIR}" && "${CHMOD:-chmod}" 755 "${WEBROOT}"
}

register_services() {
        driver_register_services
        "${SYSTEMCTL:-systemctl}" daemon-reload
        "${SYSTEMCTL:-systemctl}" enable lighttpd.service || die "Failed to enable lighttpd service."
}

activate_services() {
        "${LIGHTTPD_BIN}" -tt -f "${CONFIG_FILE}" || die "Lighttpd configuration syntax check failed."
        if ! "${SYSTEMCTL:-systemctl}" restart lighttpd.service; then
                "${JOURNALCTL}" -u lighttpd.service -n 50 --no-pager >&2 || true
                [ -f "${LOGDIR}/error.log" ] && "${CAT:-cat}" "${LOGDIR}/error.log" >&2
                die "Lighttpd failed to start."
        fi
}

verify_installation() {
        "${LIGHTTPD_BIN}" -v
        "${SYSTEMCTL:-systemctl}" is-active --quiet lighttpd.service || die "lighttpd service is not active."
        "${PRINTF:-printf}" "Lighttpd (%s/%s) ready.\n" "${DRIVER}" "${LIGHTTPD_APP}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_dependencies; check_existing_installation
prepare_environment; driver_acquire_software; driver_install_software; configure_software
apply_permissions; register_services; activate_services; verify_installation
