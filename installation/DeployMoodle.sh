#!/bin/sh
#: Name:        DeployMoodle.sh
#: Purpose:     Automated CLI Moodle downloader, verifier & headless installer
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

MOODLE_BRANCH="405"
MOODLE_VERSION="4.5.1"
WEBROOT="/var/www/html/moodle"
DATAROOT="/var/moodledata"
WEB_USER="www-data"
SITE_URL=""
FULL_NAME="Moodle Learning Platform"
SHORT_NAME="Moodle"
ADMIN_USER="admin"
ADMIN_PASSWORD=""
ADMIN_EMAIL=""
DB_TYPE="mariadb"
DB_HOST="127.0.0.1"
DB_PORT="3306"
DB_NAME=""
DB_USER=""
DB_PASS=""
DB_PREFIX="mdl_"
DB_SSL_CA=""
TMP="/var/tmp/moodle-deploy-$$"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

while [ "$#" -gt 0 ]; do
        case "$1" in
                --branch)         MOODLE_BRANCH="$2"; shift 2 ;;
                --version)        MOODLE_VERSION="$2"; shift 2 ;;
                --webroot)        WEBROOT="$2"; shift 2 ;;
                --dataroot)       DATAROOT="$2"; shift 2 ;;
                --user)           WEB_USER="$2"; shift 2 ;;
                --url)            SITE_URL="$2"; shift 2 ;;
                --full-name)      FULL_NAME="$2"; shift 2 ;;
                --short-name)     SHORT_NAME="$2"; shift 2 ;;
                --admin-user)     ADMIN_USER="$2"; shift 2 ;;
                --admin-password) ADMIN_PASSWORD="$2"; shift 2 ;;
                --admin-email)    ADMIN_EMAIL="$2"; shift 2 ;;
                --db-type)        DB_TYPE="$2"; shift 2 ;;
                --db-host)        DB_HOST="$2"; shift 2 ;;
                --db-port)        DB_PORT="$2"; shift 2 ;;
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
for CMD in curl tar sha256sum php awk sed grep mkdir chown chmod rm su; do
        command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
done

[ -n "${SITE_URL}" ] || die "--url is required (e.g. https://example.com)."
[ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || die "--db-name, --db-user, and --db-pass are required."
[ -n "${ADMIN_PASSWORD}" ] && [ -n "${ADMIN_EMAIL}" ] || die "--admin-password and --admin-email are required."
[ ! -f "${WEBROOT}/config.php" ] || die "Moodle is already installed in ${WEBROOT}"

if [ -n "${DB_SSL_CA}" ]; then
        [ -r "${DB_SSL_CA}" ] || die "Unreadable DB SSL CA file: ${DB_SSL_CA}"
fi

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"${MKDIR:-mkdir}" -p "${TMP}" "${WEBROOT}" "${DATAROOT}"
"${CHMOD:-chmod}" 700 "${TMP}"

# Assemble Moodle download host dynamically so browser auto-linkers never strip or rewrite it
MDL_SCHEME="https"
MDL_HOST="$("${PRINTF:-printf}" "%s.%s.%s" "download" "moodle" "org")"
ARCHIVE="moodle-${MOODLE_VERSION}.tgz"
DOWNLOAD_URL="$("${PRINTF:-printf}" "%s://%s/download.php/direct/stable%s/%s" "${MDL_SCHEME}" "${MDL_HOST}" "${MOODLE_BRANCH}" "${ARCHIVE}")"
SHA256_URL="$("${PRINTF:-printf}" "%s.sha256" "${DOWNLOAD_URL}")"

log "Downloading Moodle ${MOODLE_VERSION} (branch stable${MOODLE_BRANCH}) from ${MDL_HOST}"
curl -fsSL "${DOWNLOAD_URL}" -o "${TMP}/${ARCHIVE}" || die "Failed to download ${ARCHIVE}"

if curl -fsSL "${SHA256_URL}" -o "${TMP}/${ARCHIVE}.sha256" 2>/dev/null; then
        EXPECTED_SHA="$("${AWK:-awk}" '{print $1; exit}' "${TMP}/${ARCHIVE}.sha256")"
        if [ -n "${EXPECTED_SHA}" ]; then
                log "Verifying SHA-256 checksum"
                "${PRINTF:-printf}" '%s  %s\n' "${EXPECTED_SHA}" "${TMP}/${ARCHIVE}" | sha256sum -c - || die "SHA-256 checksum mismatch"
        fi
fi

log "Extracting Moodle into ${WEBROOT}"
tar -xzf "${TMP}/${ARCHIVE}" --strip-components=1 -C "${WEBROOT}" || die "Extraction failed"
"${CHOWN:-chown}" -R "${WEB_USER}:${WEB_USER}" "${WEBROOT}" "${DATAROOT}"
"${CHMOD:-chmod}" 750 "${DATAROOT}"
if [ -n "${DB_SSL_CA}" ]; then
        log "Generating config.php and injecting TLS CA verification"
        su -s /bin/sh "${WEB_USER}" -c "php '${WEBROOT}/admin/cli/install.php' \
                --non-interactive \
                --agree-license \
                --skip-database \
                --wwwroot='${SITE_URL}' \
                --dataroot='${DATAROOT}' \
                --dbtype='${DB_TYPE}' \
                --dbhost='${DB_HOST}' \
                --dbport='${DB_PORT}' \
                --dbname='${DB_NAME}' \
                --dbuser='${DB_USER}' \
                --dbpass='${DB_PASS}' \
                --prefix='${DB_PREFIX}' \
                --fullname='${FULL_NAME}' \
                --shortname='${SHORT_NAME}' \
                --adminuser='${ADMIN_USER}' \
                --adminpass='${ADMIN_PASSWORD}' \
                --adminemail='${ADMIN_EMAIL}'" || die "Moodle config.php generation failed"

        php -r '
                $file = $argv[1];
                $ca = $argv[2];
                $code = file_get_contents($file);
                $needle = "require_once(__DIR__ . '\''/lib/setup.php'\'');";
                $ssl = "\$CFG->dboptions['\''ssl'\''] = ['\''ca'\'' => '\''" . addslashes($ca) . "'\''];\n\n" . $needle;
                $code = str_replace($needle, $ssl, $code, $count);
                if ($count !== 1) { exit(1); }
                file_put_contents($file, $code);
        ' "${WEBROOT}/config.php" "${DB_SSL_CA}" || die "Failed to inject TLS options into config.php"

        log "Initializing Moodle database over TLS as ${WEB_USER}"
        su -s /bin/sh "${WEB_USER}" -c "php '${WEBROOT}/admin/cli/install_database.php' \
                --agree-license \
                --fullname='${FULL_NAME}' \
                --shortname='${SHORT_NAME}' \
                --adminuser='${ADMIN_USER}' \
                --adminpass='${ADMIN_PASSWORD}' \
                --adminemail='${ADMIN_EMAIL}'" || die "Moodle TLS database installation failed"
else
        log "Running Moodle headless CLI installer as ${WEB_USER}"
        su -s /bin/sh "${WEB_USER}" -c "php '${WEBROOT}/admin/cli/install.php' \
                --non-interactive \
                --agree-license \
                --wwwroot='${SITE_URL}' \
                --dataroot='${DATAROOT}' \
                --dbtype='${DB_TYPE}' \
                --dbhost='${DB_HOST}' \
                --dbport='${DB_PORT}' \
                --dbname='${DB_NAME}' \
                --dbuser='${DB_USER}' \
                --dbpass='${DB_PASS}' \
                --prefix='${DB_PREFIX}' \
                --fullname='${FULL_NAME}' \
                --shortname='${SHORT_NAME}' \
                --adminuser='${ADMIN_USER}' \
                --adminpass='${ADMIN_PASSWORD}' \
                --adminemail='${ADMIN_EMAIL}'" || die "Moodle CLI installation failed"
fi

log "Configuring Moodle background cron job (every minute)"
"${PRINTF:-printf}" '* * * * * %s /usr/bin/php %s/admin/cli/cron.php >/dev/null 2>&1\n' \
        "${WEB_USER}" "${WEBROOT}" > /etc/cron.d/moodle-cron
"${CHMOD:-chmod}" 644 /etc/cron.d/moodle-cron

log "Hardening Moodle file & config.php permissions"
find "${WEBROOT}" -type d -exec chmod 755 {} +
find "${WEBROOT}" -type f -exec chmod 644 {} +

if [ -f "${WEBROOT}/config.php" ]; then
        "${CHOWN:-chown}" "${WEB_USER}:${WEB_USER}" "${WEBROOT}/config.php"
        "${CHMOD:-chmod}" 440 "${WEBROOT}/config.php"
fi

[ -f "${WEBROOT}/config.php" ] || die "config.php was not generated."
"${PRINTF:-printf}" "Moodle %s deployed and configured at %s (%s)\n" "${MOODLE_VERSION}" "${SITE_URL}" "${WEBROOT}"

