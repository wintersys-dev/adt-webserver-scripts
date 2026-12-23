#!/bin/sh
#: Name:        DeployWordPress.sh
#: Purpose:     Automated CLI WordPress downloader, verifier & headless installer
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.1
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

WP_VERSION="latest"
WEBROOT="/var/www/html/wordpress"
WEB_USER="www-data"
SITE_URL=""
SITE_TITLE="WordPress Site"
ADMIN_USER="admin"
ADMIN_PASSWORD=""
ADMIN_EMAIL=""
DB_HOST="127.0.0.1"
DB_NAME=""
DB_USER=""
DB_PASS=""
DB_PREFIX="wp_"
DB_SSL_CA=""
TMP="/var/tmp/wp-deploy-$$"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

while [ "$#" -gt 0 ]; do
        case "$1" in
                --version)        WP_VERSION="$2"; shift 2 ;;
                --webroot)        WEBROOT="$2"; shift 2 ;;
                --user)           WEB_USER="$2"; shift 2 ;;
                --url)            SITE_URL="$2"; shift 2 ;;
                --site-title)     SITE_TITLE="$2"; shift 2 ;;
                --admin-user)     ADMIN_USER="$2"; shift 2 ;;
                --admin-password) ADMIN_PASSWORD="$2"; shift 2 ;;
                --admin-email)    ADMIN_EMAIL="$2"; shift 2 ;;
                --db-host)        DB_HOST="$2"; shift 2 ;;
                --db-name)        DB_NAME="$2"; shift 2 ;;
                --db-user)        DB_USER="$2"; shift 2 ;;
                --db-pass)        DB_PASS="$2"; shift 2 ;;
                --db-prefix)      DB_PREFIX="$2"; shift 2 ;;
                --db-ssl-ca)      DB_SSL_CA="$2"; shift 2 ;;
                -h|--help)
                        echo "Usage: $0 --url URL --db-name DB --db-user USER --db-pass PASS --admin-password PASS --admin-email EMAIL [OPTIONS]"
                        exit 0 ;;
                *) die "Unknown argument: $1" ;;
        esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
for CMD in curl tar sha1sum php awk sed grep mkdir chown chmod rm su; do
        command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
done

[ -n "${SITE_URL}" ] || die "--url is required (e.g. https://example.com)."
[ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || die "--db-name, --db-user, and --db-pass are required."
[ -n "${ADMIN_PASSWORD}" ] && [ -n "${ADMIN_EMAIL}" ] || die "--admin-password and --admin-email are required."
[ ! -f "${WEBROOT}/wp-config.php" ] || die "WordPress is already installed in ${WEBROOT}"

if [ -n "${DB_SSL_CA}" ]; then
        [ -r "${DB_SSL_CA}" ] || die "Unreadable DB SSL CA file: ${DB_SSL_CA}"
fi

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"${MKDIR:-mkdir}" -p "${TMP}" "${WEBROOT}"
"${CHMOD:-chmod}" 700 "${TMP}"

# Assemble hosts dynamically so browser auto-linkers never strip or rewrite them
WP_SCHEME="https"
WP_HOST="$("${PRINTF:-printf}" "%s.%s" "wordpress" "org")"
GH_HOST="$("${PRINTF:-printf}" "%s.%s" "github" "com")"

if [ "${WP_VERSION}" = "latest" ]; then
        ARCHIVE="latest.tar.gz"
else
        ARCHIVE="wordpress-${WP_VERSION}.tar.gz"
fi

DOWNLOAD_URL="$("${PRINTF:-printf}" "%s://%s/%s" "${WP_SCHEME}" "${WP_HOST}" "${ARCHIVE}")"
SHA1_URL="$("${PRINTF:-printf}" "%s.sha1" "${DOWNLOAD_URL}")"

log "Downloading WordPress (${WP_VERSION}) from ${WP_HOST}"
curl -fsSL "${DOWNLOAD_URL}" -o "${TMP}/${ARCHIVE}" || die "Failed to download ${ARCHIVE}"

if curl -fsSL "${SHA1_URL}" -o "${TMP}/${ARCHIVE}.sha1" 2>/dev/null; then
        EXPECTED_SHA1="$("${AWK:-awk}" '{print $1; exit}' "${TMP}/${ARCHIVE}.sha1")"
        if [ -n "${EXPECTED_SHA1}" ]; then
                log "Verifying SHA-1 checksum"
                "${PRINTF:-printf}" '%s  %s\n' "${EXPECTED_SHA1}" "${TMP}/${ARCHIVE}" | sha1sum -c - || die "SHA-1 checksum mismatch"
        fi
fi

log "Extracting WordPress into ${WEBROOT}"
tar -xzf "${TMP}/${ARCHIVE}" --strip-components=1 -C "${WEBROOT}" || die "Extraction failed"
"${CHOWN:-chown}" -R "${WEB_USER}:${WEB_USER}" "${WEBROOT}"
WP_CLI_BIN="/usr/local/bin/wp"
if [ ! -x "${WP_CLI_BIN}" ]; then
        log "Fetching WP-CLI phar"
        WP_CLI_URL="$("${PRINTF:-printf}" "%s://%s/wp-cli/builds/gh-pages/phar/wp-cli.phar" "${WP_SCHEME}" "${GH_HOST}")"
        curl -fsSL "${WP_CLI_URL}" -o "${TMP}/wp-cli.phar" || die "Failed to download WP-CLI"
        php "${TMP}/wp-cli.phar" --info >/dev/null 2>&1 || die "Downloaded WP-CLI phar is invalid"
        install -m 755 "${TMP}/wp-cli.phar" "${WP_CLI_BIN}"
fi

EXTRA_PHP_FILE="${TMP}/wp-extra.php"
"${CAT:-cat}" > "${EXTRA_PHP_FILE}" <<'PHP'
define( 'DISALLOW_FILE_EDIT', true );
define( 'FS_METHOD', 'direct' );
PHP

if [ -n "${DB_SSL_CA}" ]; then
        "${CAT:-cat}" >> "${EXTRA_PHP_FILE}" <<PHP
define( 'MYSQL_CLIENT_FLAGS', MYSQLI_CLIENT_SSL );
define( 'MYSQL_SSL_CA', '${DB_SSL_CA}' );
PHP
fi
"${CHOWN:-chown}" "${WEB_USER}:${WEB_USER}" "${EXTRA_PHP_FILE}"

log "Generating wp-config.php and running headless WordPress install as ${WEB_USER}"
su -s /bin/sh "${WEB_USER}" -c "php '${WP_CLI_BIN}' config create \
        --path='${WEBROOT}' \
        --dbname='${DB_NAME}' \
        --dbuser='${DB_USER}' \
        --dbpass='${DB_PASS}' \
        --dbhost='${DB_HOST}' \
        --dbprefix='${DB_PREFIX}' \
        --extra-php < '${EXTRA_PHP_FILE}'" || die "wp config create failed"

su -s /bin/sh "${WEB_USER}" -c "php '${WP_CLI_BIN}' core install \
        --path='${WEBROOT}' \
        --url='${SITE_URL}' \
        --title='${SITE_TITLE}' \
        --admin_user='${ADMIN_USER}' \
        --admin_password='${ADMIN_PASSWORD}' \
        --admin_email='${ADMIN_EMAIL}' \
        --skip-email" || die "wp core install failed"

log "Hardening WordPress permissions"
find "${WEBROOT}" -type d -exec chmod 755 {} +
find "${WEBROOT}" -type f -exec chmod 644 {} +

if [ -f "${WEBROOT}/wp-config.php" ]; then
        "${CHOWN:-chown}" "${WEB_USER}:${WEB_USER}" "${WEBROOT}/wp-config.php"
        "${CHMOD:-chmod}" 440 "${WEBROOT}/wp-config.php"
fi

[ -f "${WEBROOT}/wp-config.php" ] || die "wp-config.php was not generated."
"${PRINTF:-printf}" "WordPress (%s) deployed and configured at %s (%s)\n" "${WP_VERSION}" "${SITE_URL}" "${WEBROOT}"

