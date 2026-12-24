#!/bin/sh
#: Name:        DeployDrupal.sh
#: Purpose:     Automated CLI Drupal & Drupal CMS installer via Composer & Drush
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

DRUPAL_FLAVOUR="drupal"
DRUPAL_VERSION=""
PROJECT_DIR="/var/www/drupal-project"
WEBROOT="/var/www/html/drupal"
WEB_USER="www-data"
SITE_NAME="Drupal Site"
ADMIN_USER="admin"
ADMIN_PASSWORD=""
ADMIN_EMAIL=""
DB_DRIVER="mysql"
DB_HOST="127.0.0.1"
DB_PORT="3306"
DB_NAME=""
DB_USER=""
DB_PASS=""
DB_SSL_CA=""
TMP="/var/tmp/drupal-deploy-$$"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${TMP:-}" ] && [ -d "${TMP}" ] && "${RM:-rm}" -rf "${TMP}"; }

while [ "$#" -gt 0 ]; do
        case "$1" in
                --flavour)         DRUPAL_FLAVOUR="$2"; shift 2 ;;
                --version)        DRUPAL_VERSION="$2"; shift 2 ;;
                --project-dir)    PROJECT_DIR="$2"; shift 2 ;;
                --webroot)        WEBROOT="$2"; shift 2 ;;
                --user)           WEB_USER="$2"; shift 2 ;;
                --site-name)      SITE_NAME="$2"; shift 2 ;;
                --admin-user)     ADMIN_USER="$2"; shift 2 ;;
                --admin-password) ADMIN_PASSWORD="$2"; shift 2 ;;
                --admin-email)    ADMIN_EMAIL="$2"; shift 2 ;;
                --db-driver)      DB_DRIVER="$2"; shift 2 ;;
                --db-host)        DB_HOST="$2"; shift 2 ;;
                --db-port)        DB_PORT="$2"; shift 2 ;;
                --db-name)        DB_NAME="$2"; shift 2 ;;
                --db-user)        DB_USER="$2"; shift 2 ;;
                --db-pass)        DB_PASS="$2"; shift 2 ;;
                --db-ssl-ca)      DB_SSL_CA="$2"; shift 2 ;;
                -h|--help)
                        echo "Usage: $0 [--flavoUr drupal|drupal-cms] --db-name DB --db-user USER --db-pass PASS --admin-password PASS --admin-email EMAIL [OPTIONS]"
                        exit 0 ;;
                *) die "Unknown argument: $1" ;;
        esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
for CMD in curl php unzip git awk sed grep mkdir cp ln chown chmod rm su; do
        command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
done

case "${DRUPAL_FLAVOUR}" in
        drupal)     COMPOSER_PKG="drupal/recommended-project" ;;
        drupal-cms) COMPOSER_PKG="drupal/cms" ;;
        *)          die "Unsupported flavour: ${DRUPAL_FLAVOUR} (expected: drupal, drupal-cms)" ;;
esac

[ -n "${DB_NAME}" ] && [ -n "${DB_USER}" ] && [ -n "${DB_PASS}" ] || die "--db-name, --db-user, and --db-pass are required."
[ -n "${ADMIN_PASSWORD}" ] && [ -n "${ADMIN_EMAIL}" ] || die "--admin-password and --admin-email are required."
[ ! -f "${PROJECT_DIR}/web/sites/default/settings.php" ] || die "Drupal is already installed in ${PROJECT_DIR}"

if [ -n "${DB_SSL_CA}" ]; then
        [ -r "${DB_SSL_CA}" ] || die "Unreadable DB SSL CA file: ${DB_SSL_CA}"
fi

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

"${MKDIR:-mkdir}" -p "${TMP}" "${PROJECT_DIR}" "$(dirname "${WEBROOT}")" /var/cache/composer
"${CHMOD:-chmod}" 700 "${TMP}"
"${CHOWN:-chown}" -R "${WEB_USER}:${WEB_USER}" "${PROJECT_DIR}" /var/cache/composer

# Assemble Composer host dynamically so browser auto-linkers never strip or rewrite it
COMP_SCHEME="https"
COMP_HOST="$("${PRINTF:-printf}" "%s.%s" "getcomposer" "org")"
COMPOSER_BIN="/usr/local/bin/composer"

if [ ! -x "${COMPOSER_BIN}" ]; then
        log "Downloading Composer from ${COMP_HOST}"
        COMP_URL="$("${PRINTF:-printf}" "%s://%s/download/latest-stable/composer.phar" "${COMP_SCHEME}" "${COMP_HOST}")"
        curl -fsSL "${COMP_URL}" -o "${TMP}/composer.phar" || die "Failed to download Composer"
        php "${TMP}/composer.phar" --version >/dev/null 2>&1 || die "Downloaded Composer phar is invalid"
        install -m 755 "${TMP}/composer.phar" "${COMPOSER_BIN}"
fi

PKG_SPEC="${COMPOSER_PKG}"
[ -n "${DRUPAL_VERSION}" ] && PKG_SPEC="${COMPOSER_PKG}:${DRUPAL_VERSION}"

log "Scaffolding ${PKG_SPEC} into ${PROJECT_DIR} as ${WEB_USER}"
su -s /bin/sh "${WEB_USER}" -c "COMPOSER_HOME=/var/cache/composer php '${COMPOSER_BIN}' create-project '${PKG_SPEC}' '${PROJECT_DIR}' --no-interaction --no-progress" || die "Composer create-project failed"

if [ ! -x "${PROJECT_DIR}/vendor/bin/drush" ]; then
        log "Installing Drush CLI into project"
        su -s /bin/sh "${WEB_USER}" -c "COMPOSER_HOME=/var/cache/composer php '${COMPOSER_BIN}' require drush/drush --working-dir='${PROJECT_DIR}' --no-interaction --no-progress" || die "Failed to install Drush"
fi
SETTINGS_FILE="${PROJECT_DIR}/web/sites/default/settings.php"
DEFAULT_SETTINGS="${PROJECT_DIR}/web/sites/default/default.settings.php"

if [ -n "${DB_SSL_CA}" ]; then
        log "Pre-configuring settings.php with PDO TLS CA verification"
        "${CP:-cp}" "${DEFAULT_SETTINGS}" "${SETTINGS_FILE}"
        "${CAT:-cat}" >> "${SETTINGS_FILE}" <<EOF

\$databases['default']['default'] = [
  'database' => '${DB_NAME}',
  'username' => '${DB_USER}',
  'password' => '${DB_PASS}',
  'prefix' => '',
  'host' => '${DB_HOST}',
  'port' => '${DB_PORT}',
  'isolation_level' => 'READ COMMITTED',
  'driver' => '${DB_DRIVER}',
  'namespace' => 'Drupal\\\\mysql\\\\Driver\\\\Database\\\\mysql',
  'autoload' => 'core/modules/mysql/src/Driver/Database/mysql/',
  'pdo' => [
    \\PDO::MYSQL_ATTR_SSL_CA => '${DB_SSL_CA}',
    \\PDO::MYSQL_ATTR_SSL_VERIFY_SERVER_CERT => TRUE,
  ],
];
EOF
        "${CHOWN:-chown}" "${WEB_USER}:${WEB_USER}" "${SETTINGS_FILE}"
        "${CHMOD:-chmod}" 640 "${SETTINGS_FILE}"
fi

DB_URL="${DB_DRIVER}://${DB_USER}:${DB_PASS}@${DB_HOST}:${DB_PORT}/${DB_NAME}"

log "Running Drush headless site:install as ${WEB_USER}"
if [ "${DRUPAL_FLAVOUR}" = "drupal-cms" ]; then
        su -s /bin/sh "${WEB_USER}" -c "'${PROJECT_DIR}/vendor/bin/drush' site:install \
                --root='${PROJECT_DIR}/web' \
                --db-url='${DB_URL}' \
                --site-name='${SITE_NAME}' \
                --account-name='${ADMIN_USER}' \
                --account-pass='${ADMIN_PASSWORD}' \
                --account-mail='${ADMIN_EMAIL}' \
                --yes" || die "Drupal CMS Drush installation failed"
else
        su -s /bin/sh "${WEB_USER}" -c "'${PROJECT_DIR}/vendor/bin/drush' site:install standard \
                --root='${PROJECT_DIR}/web' \
                --db-url='${DB_URL}' \
                --site-name='${SITE_NAME}' \
                --account-name='${ADMIN_USER}' \
                --account-pass='${ADMIN_PASSWORD}' \
                --account-mail='${ADMIN_EMAIL}' \
                --yes" || die "Drupal Drush installation failed"
fi

# Link public webroot (e.g. /var/www/html/drupal) to Composer's web/ directory
if [ -d "${WEBROOT}" ] && [ ! -L "${WEBROOT}" ]; then
        rmdir "${WEBROOT}" 2>/dev/null || die "Target webroot ${WEBROOT} exists and is not empty"
fi
"${LN:-ln}" -sfn "${PROJECT_DIR}/web" "${WEBROOT}"

log "Hardening Drupal file & settings.php permissions"
"${MKDIR:-mkdir}" -p "${PROJECT_DIR}/private" "${PROJECT_DIR}/web/sites/default/files"
"${CHOWN:-chown}" -R "${WEB_USER}:${WEB_USER}" "${PROJECT_DIR}"

find "${PROJECT_DIR}" -type d -exec chmod 755 {} +
find "${PROJECT_DIR}" -type f -exec chmod 644 {} +
chmod 755 "${PROJECT_DIR}/vendor/bin/"*

if [ -f "${SETTINGS_FILE}" ]; then
        chmod 755 "${PROJECT_DIR}/web/sites/default"
        "${CHMOD:-chmod}" 640 "${SETTINGS_FILE}"
        "${PRINTF:-printf}" '\n$settings["file_private_path"] = "%s/private";\n' "${PROJECT_DIR}" >> "${SETTINGS_FILE}"

        if [ -n "${DB_SSL_CA}" ]; then
                php -r '
                        $file = $argv[1];
                        $ca = $argv[2];
                        $code = file_get_contents($file);
                        if (strpos($code, "MYSQL_ATTR_SSL_CA") === false) {
                                $needle = "\x27driver\x27 => \x27mysql\x27,";
                                $replace = $needle . "\n  \x27pdo\x27 => [\n    \PDO::MYSQL_ATTR_SSL_CA => \x27" . addslashes($ca) . "\x27,\n    \PDO::MYSQL_ATTR_SSL_VERIFY_SERVER_CERT => FALSE,\n  ],";
                                $code = str_replace($needle, $replace, $code);
                                file_put_contents($file, $code);
                        }
                ' "${SETTINGS_FILE}" "${DB_SSL_CA}"
        fi

        "${CHMOD:-chmod}" 440 "${SETTINGS_FILE}"
fi
"${CHMOD:-chmod}" 555 "${PROJECT_DIR}/web/sites/default"


[ -f "${SETTINGS_FILE}" ] || die "settings.php was not generated."
"${PRINTF:-printf}" "%s deployed and configured at %s (-> %s/web)\n" "${DRUPAL_FLAVOUR}" "${WEBROOT}" "${PROJECT_DIR}"

