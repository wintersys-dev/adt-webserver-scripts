#!/bin/sh
#: Name:        DeployJoomla.sh
#: Purpose:     Automated CLI Joomla downloader, verifier & headless installer
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.2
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

JOOMLA_VERSION="5.2.3"
WEBROOT="/var/www/html/joomla"
WEB_USER="www-data"
SITE_NAME="Joomla Site"
ADMIN_USER="admin"
ADMIN_USERNAME="admin"
ADMIN_PASSWORD=""
ADMIN_EMAIL=""
DB_TYPE="mysqli"
DB_HOST="127.0.0.1"
DB_NAME=""
DB_USER=""
DB_PASS=""
DB_PREFIX="jos_"
DB_SSL_CA=""
TMP="/var/tmp/joomla-deploy-$$"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

while [ "$#" -gt 0 ]; do
        case "$1" in
                --version)        JOOMLA_VERSION="$2"; shift 2 ;;
                --webroot)        WEBROOT="$2"; shift 2 ;;
                --user)           WEB_USER="$2"; shift 2 ;;
                --site-name)      SITE_NAME="$2"; shift 2 ;;
                --admin-user)     ADMIN_USER="$2"; shift 2 ;;
                --admin-username) ADMIN_USERNAME="$2"; shift 2 ;;
                --admin-password) ADMIN_PASSWORD="$2"; shift 2 ;;
                --admin-email)    ADMIN_EMAIL="$2"; shift 2 ;;
                --db-type)        DB_TYPE="$2"; shift 2 ;;
                --db-host)        DB_HOST="$2"; shift 2 ;;
                --db-name)        DB_NAME="$2"; shift 2 ;;
                --db-user)        DB_USER="$2"; shift 2 ;;
                --db-pass)        DB_PASS="$2"; shift 2 ;;
                --db-prefix)      DB_PREFIX="$2"; shift 2 ;;
                --db-ssl-ca)      DB_SSL_CA="$2"; shift 2 ;;
                -h|--help)
                        echo "Usage: $0 --db-name DB --db-user USER --db-pass PASS --admin-password PASS --admin-email EMAIL [OPTIONS]"
                        exit 0 ;;
                *) die "Unknown argument: $1" ;;
        esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
for CMD in curl tar sha256sum php awk sed grep mkdir chown chmod rm su; do
        command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
done

[ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || die "--db-name, --db-user, and --db-pass are required."
[ -n "${ADMIN_PASSWORD}" ] && [ -n "${ADMIN_EMAIL}" ] || die "--admin-password and --admin-email are required."
[ ! -f "${WEBROOT}/configuration.php" ] || die "Joomla is already installed in ${WEBROOT}"

if [ -n "${DB_SSL_CA}" ]; then
        [ -r "${DB_SSL_CA}" ] || die "Unreadable DB SSL CA file: ${DB_SSL_CA}"
fi

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"${MKDIR:-mkdir}" -p "${TMP}" "${WEBROOT}"
"${CHMOD:-chmod}" 700 "${TMP}"

VER_TAG="$(printf '%s' "${JOOMLA_VERSION}" | "${SED:-sed}" 's/\./-/g')"
ARCHIVE="Joomla_${VER_TAG}-Stable-Full_Package.tar.gz"

# Assemble GitHub host dynamically so browser auto-linkers never strip or rewrite it
GH_SCHEME="https"
GH_HOST="$("${PRINTF:-printf}" "%s.%s" "github" "com")"
GH_PATH="joomla/joomla-cms/releases/download/${JOOMLA_VERSION}"

DOWNLOAD_URL="$("${PRINTF:-printf}" "%s://%s/%s/%s" "${GH_SCHEME}" "${GH_HOST}" "${GH_PATH}" "${ARCHIVE}")"
SHA_URL="$("${PRINTF:-printf}" "%s://%s/%s/%s.sha256" "${GH_SCHEME}" "${GH_HOST}" "${GH_PATH}" "${ARCHIVE}")"

log "Downloading Joomla ${JOOMLA_VERSION} from ${GH_HOST}"
curl -fsSL "${DOWNLOAD_URL}" -o "${TMP}/${ARCHIVE}" || die "Failed to download ${ARCHIVE}"

if curl -fsSL "${SHA_URL}" -o "${TMP}/${ARCHIVE}.sha256" 2>/dev/null; then
        EXPECTED_SHA="$("${AWK:-awk}" '{print $1; exit}' "${TMP}/${ARCHIVE}.sha256")"
        if [ -n "${EXPECTED_SHA}" ]; then
                log "Verifying SHA-256 checksum"
                "${PRINTF:-printf}" '%s  %s\n' "${EXPECTED_SHA}" "${TMP}/${ARCHIVE}" | sha256sum -c - || die "SHA-256 checksum mismatch"
        fi
fi

log "Extracting Joomla into ${WEBROOT}"
tar -xzf "${TMP}/${ARCHIVE}" -C "${WEBROOT}" || die "Extraction failed"
"${CHOWN:-chown}" -R "${WEB_USER}:${WEB_USER}" "${WEBROOT}"
DB_SSL_OPTS=""
if [ -n "${DB_SSL_CA}" ]; then
        DB_SSL_OPTS="--db-encryption=2 --db-ssl-ca='${DB_SSL_CA}' --db-ssl-verify-server-cert=1"
fi

log "Running Joomla headless CLI installer as ${WEB_USER}"
su -s /bin/sh "${WEB_USER}" -c "php '${WEBROOT}/installation/joomla.php' install \
        --site-name='${SITE_NAME}' \
        --admin-user='${ADMIN_USER}' \
        --admin-username='${ADMIN_USERNAME}' \
        --admin-password='${ADMIN_PASSWORD}' \
        --admin-email='${ADMIN_EMAIL}' \
        --db-type='${DB_TYPE}' \
        --db-host='${DB_HOST}' \
        --db-name='${DB_NAME}' \
        --db-user='${DB_USER}' \
        --db-pass='${DB_PASS}' \
        --db-prefix='${DB_PREFIX}' \
        ${DB_SSL_OPTS} \
        --no-interaction" || die "Joomla CLI installation failed"

log "Removing installation directory and hardening permissions"
"${RM:-rm}" -rf "${WEBROOT}/installation"

find "${WEBROOT}" -type d -exec chmod 755 {} +
find "${WEBROOT}" -type f -exec chmod 644 {} +

if [ -f "${WEBROOT}/configuration.php" ]; then
        "${CHOWN:-chown}" "${WEB_USER}:${WEB_USER}" "${WEBROOT}/configuration.php"
        "${CHMOD:-chmod}" 440 "${WEBROOT}/configuration.php"
fi

[ -f "${WEBROOT}/configuration.php" ] || die "configuration.php was not generated."
"${PRINTF:-printf}" "Joomla %s deployed and configured in %s\n" "${JOOMLA_VERSION}" "${WEBROOT}"

