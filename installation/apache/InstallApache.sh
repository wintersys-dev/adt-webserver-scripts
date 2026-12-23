#!/bin/sh
#: Name:        InstallApache.sh
#: Purpose:     Modular Apache HTTP Server pluggable installer orchestrator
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
APACHE_VERSION=""
APACHE_PORT="80"
BIND_ADDRESS="0.0.0.0"
APACHE_USER="www-data"
APACHE_APP="static"
PHP_SOCKET=""
SSL_CERT=""
SSL_KEY=""
SERVER_NAME="_"

DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/apache/drivers}"
APP_DIR="${APP_DIR:-${HOME}/installation/apache/apps}"
WEBROOT="/var/www/html"
LOGDIR="/var/log/apache2"
CONFIGDIR="/etc/apache2"
UNIT="/etc/systemd/system/apache2.service"
TMP="/var/tmp/apache-install-$$"
APACHECTL_BIN="/usr/sbin/apache2ctl"

usage() {
        "${CAT:-cat}" <<EOF
Usage: $0 [--driver nala|source] [--version VERSION] [--app NAME] [OPTIONS]
  --driver DRIVER         nala or source (default: nala)
  --version VERSION       Apache httpd version (required for source, e.g. 2.4.63)
  --app NAME              App template in apps/ (static, joomla, wordpress, drupal, moodle)
  --php-socket PATH       PHP-FPM Unix socket (auto-detected if omitted for PHP apps)
  --webroot PATH          DocumentRoot directory (default: /var/www/html)
  --port PORT             HTTP port (default: 80)
  --bind-address ADDRESS  Listen address (default: 0.0.0.0)
  --user USER             Worker user (default: www-data)
  --server-name NAME      Vhost ServerName/ServerAlias (default: _)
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
                        --version)      [ "$#" -ge 2 ] || die "Missing version"; APACHE_VERSION="$2"; shift 2 ;;
                        --app)          [ "$#" -ge 2 ] || die "Missing app"; APACHE_APP="$2"; shift 2 ;;
                        --php-socket)   [ "$#" -ge 2 ] || die "Missing php-socket"; PHP_SOCKET="$2"; shift 2 ;;
                        --webroot)      [ "$#" -ge 2 ] || die "Missing webroot"; WEBROOT="$2"; shift 2 ;;
                        --port)         [ "$#" -ge 2 ] || die "Missing port"; APACHE_PORT="$2"; shift 2 ;;
                        --bind-address) [ "$#" -ge 2 ] || die "Missing bind-address"; BIND_ADDRESS="$2"; shift 2 ;;
                        --user)         [ "$#" -ge 2 ] || die "Missing user"; APACHE_USER="$2"; shift 2 ;;
                        --server-name)  [ "$#" -ge 2 ] || die "Missing server-name"; SERVER_NAME="$2"; shift 2 ;;
                        --ssl-cert)     [ "$#" -ge 2 ] || die "Missing ssl-cert"; SSL_CERT="$2"; shift 2 ;;
                        --ssl-key)      [ "$#" -ge 2 ] || die "Missing ssl-key"; SSL_KEY="$2"; shift 2 ;;
                        -h|--help)      usage; exit 0 ;;
                        *)              usage >&2; die "Unknown argument: $1" ;;
                esac
        done

        case "${DRIVER}" in nala|source) ;; *) die "Unsupported driver: ${DRIVER}" ;; esac
        case "${APACHE_APP}" in *[!a-zA-Z0-9_-]*|"") die "Invalid app name: ${APACHE_APP}" ;; esac

        APP_TEMPLATE="${APP_DIR}/${APACHE_APP}.conf"
        [ -r "${APP_TEMPLATE}" ] || die "Unsupported app profile: ${APACHE_APP} (missing ${APP_TEMPLATE})"

        if [ -n "${APACHE_VERSION}" ]; then
                case "${APACHE_VERSION}" in *[!0-9.]*|.*|*.|*..*) die "Invalid version: ${APACHE_VERSION}" ;; esac
        fi
        case "${APACHE_PORT}" in ""|*[!0-9]*|0*) die "Invalid port: ${APACHE_PORT}" ;; esac
        [ "${#APACHE_PORT}" -gt 5 ] || [ "${APACHE_PORT}" -gt 65535 ] && die "Port out of range"

        if [ -n "${SSL_CERT}" ] || [ -n "${SSL_KEY}" ]; then
                [ -r "${SSL_CERT}" ] || die "Unreadable SSL cert: ${SSL_CERT}"
                [ -r "${SSL_KEY}" ] || die "Unreadable SSL key: ${SSL_KEY}"
        fi

        if [ "${APACHE_APP}" != "static" ] && [ -z "${PHP_SOCKET}" ]; then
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
        "${SYSTEMCTL:-systemctl}" is-active --quiet apache2.service 2>/dev/null && die "Apache service already running."
        driver_check_existing
}

prepare_environment() {
        "${MKDIR:-mkdir}" -p "${TMP}" && "${CHMOD:-chmod}" 700 "${TMP}"
        "${GETENT}" group "${APACHE_USER}" >/dev/null 2>&1 || "${GROUPADD}" --system "${APACHE_USER}"
        "${ID:-id}" "${APACHE_USER}" >/dev/null 2>&1 || "${USERADD}" --system --gid "${APACHE_USER}" --home-dir /nonexistent --shell /usr/sbin/nologin "${APACHE_USER}"
}
configure_software() {
        log "Writing shared Apache configuration (app: ${APACHE_APP})"
        "${MKDIR:-mkdir}" -p "${CONFIGDIR}/conf-available" "${CONFIGDIR}/conf-enabled" "${CONFIGDIR}/sites-available" "${CONFIGDIR}/sites-enabled" "${CONFIGDIR}/snippets" "${WEBROOT}" "${LOGDIR}"
        "${RM:-rm}" -f "${CONFIGDIR}/sites-enabled/"*.conf

        PRIMARY_NAME="$(printf '%s' "${SERVER_NAME}" | "${AWK:-awk}" '{print $1}')"
        ALIAS_NAMES="$(printf '%s' "${SERVER_NAME}" | "${AWK:-awk}" '{$1=""; sub(/^[ \t]+/, ""); print}')"
        ALIAS_LINE=""
        [ -n "${ALIAS_NAMES}" ] && ALIAS_LINE="ServerAlias ${ALIAS_NAMES}"

        "${CAT:-cat}" > "${CONFIGDIR}/snippets/ssl-hardened.conf" <<'EOF'
Protocols h2 http/1.1
SSLProtocol -all +TLSv1.3
SSLOpenSSLConfCmd Ciphersuites TLS_AES_256_GCM_SHA384:TLS_CHACHA20_POLY1305_SHA256:TLS_AES_128_GCM_SHA256
SSLOpenSSLConfCmd Curves X25519:secp384r1
SSLHonorCipherOrder off
SSLSessionTickets off

Header always set Strict-Transport-Security "max-age=63072000; includeSubDomains"
Header always set X-Frame-Options "SAMEORIGIN"
Header always set X-Content-Type-Options "nosniff"
Header always set Referrer-Policy "strict-origin-when-cross-origin"
Header always set Permissions-Policy "camera=(), microphone=(), geolocation=(), payment=()"
EOF

        "${CAT:-cat}" > "${CONFIGDIR}/conf-available/security-hardening.conf" <<'EOF'
ServerTokens Prod
ServerSignature Off
TraceEnable Off
FileETag None
EOF
        "${LN:-ln}" -sf "${CONFIGDIR}/conf-available/security-hardening.conf" "${CONFIGDIR}/conf-enabled/security-hardening.conf"

        "${SED:-sed}" \
                -e "s|__PHP_SOCKET__|${PHP_SOCKET}|g" \
                -e "s|__WEBROOT__|${WEBROOT}|g" \
                "${APP_TEMPLATE}" > "${CONFIGDIR}/snippets/app-routes.conf"

        if [ -n "${SSL_CERT}" ] && [ -n "${SSL_KEY}" ]; then
                if [ "${BIND_ADDRESS}" = "0.0.0.0" ]; then
                        "${PRINTF:-printf}" 'Listen 443 https\n' > "${CONFIGDIR}/ports.conf"
                        VHOST_BIND="*:443"
                else
                        "${PRINTF:-printf}" 'Listen %s:443 https\n' "${BIND_ADDRESS}" > "${CONFIGDIR}/ports.conf"
                        VHOST_BIND="${BIND_ADDRESS}:443"
                fi

                "${CAT:-cat}" > "${CONFIGDIR}/sites-available/default.conf" <<EOF
<VirtualHost ${VHOST_BIND}>
    ServerName ${PRIMARY_NAME}
    ${ALIAS_LINE}
    DocumentRoot ${WEBROOT}

    ErrorLog ${LOGDIR}/error.log
    CustomLog ${LOGDIR}/access.log combined

    SSLEngine on
    SSLCertificateFile ${SSL_CERT}
    SSLCertificateKeyFile ${SSL_KEY}
    Include ${CONFIGDIR}/snippets/ssl-hardened.conf

    Include ${CONFIGDIR}/snippets/app-routes.conf
</VirtualHost>
EOF
        else
                if [ "${BIND_ADDRESS}" = "0.0.0.0" ]; then
                        "${PRINTF:-printf}" 'Listen %s\n' "${APACHE_PORT}" > "${CONFIGDIR}/ports.conf"
                        VHOST_BIND="*:${APACHE_PORT}"
                else
                        "${PRINTF:-printf}" 'Listen %s:%s\n' "${BIND_ADDRESS}" "${APACHE_PORT}" > "${CONFIGDIR}/ports.conf"
                        VHOST_BIND="${BIND_ADDRESS}:${APACHE_PORT}"
                fi

                "${CAT:-cat}" > "${CONFIGDIR}/sites-available/default.conf" <<EOF
<VirtualHost ${VHOST_BIND}>
    ServerName ${PRIMARY_NAME}
    ${ALIAS_LINE}
    DocumentRoot ${WEBROOT}

    ErrorLog ${LOGDIR}/error.log
    CustomLog ${LOGDIR}/access.log combined

    Include ${CONFIGDIR}/snippets/app-routes.conf
</VirtualHost>
EOF
        fi

        "${LN:-ln}" -sf "${CONFIGDIR}/sites-available/default.conf" "${CONFIGDIR}/sites-enabled/default.conf"
        [ -f "${WEBROOT}/index.html" ] || "${PRINTF:-printf}" '<h1>Apache Ready</h1>\n' > "${WEBROOT}/index.html"
        driver_configure_backend
}

apply_permissions() {
        "${CHOWN:-chown}" -R root:root "${CONFIGDIR}"
        "${CHMOD:-chmod}" 755 "${CONFIGDIR}" "${CONFIGDIR}/snippets"
        "${CHOWN:-chown}" -R "${APACHE_USER}:${APACHE_USER}" "${LOGDIR}" "${WEBROOT}"
        "${CHMOD:-chmod}" 750 "${LOGDIR}" && "${CHMOD:-chmod}" 755 "${WEBROOT}"
}

register_services() {
        driver_register_services
        "${SYSTEMCTL:-systemctl}" daemon-reload
        "${SYSTEMCTL:-systemctl}" enable apache2.service || die "Failed to enable apache2 service."
}

activate_services() {
        "${APACHECTL_BIN}" -t || die "Apache configuration syntax check failed."
        if ! "${SYSTEMCTL:-systemctl}" restart apache2.service; then
                "${JOURNALCTL}" -u apache2.service -n 50 --no-pager >&2 || true
                [ -f "${LOGDIR}/error.log" ] && "${CAT:-cat}" "${LOGDIR}/error.log" >&2
                die "Apache failed to start."
        fi
}

verify_installation() {
        /usr/sbin/apache2 -v
        "${SYSTEMCTL:-systemctl}" is-active --quiet apache2.service || die "apache2 service is not active."
        "${PRINTF:-printf}" "Apache (%s/%s) ready.\n" "${DRIVER}" "${APACHE_APP}"
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"; check_environment; check_dependencies; check_existing_installation
prepare_environment; driver_acquire_software; driver_install_software; configure_software
apply_permissions; register_services; activate_services; verify_installation
