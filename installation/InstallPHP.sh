#!/bin/sh
set -eu

# ==================================================
# PHP Nala Installer + Sury/Ondrej Repo, Manifest & Dynamic Sizing
# ==================================================

PHP_VERSION=""
EXTENSIONS=""
FPM_LISTEN=""
FPM_USER=""
FPM_GROUP=""
INSTALL_COMPOSER=""
PHP_WORKER_MB=""
MANIFEST_FILE=""
CLI_ONLY=0

HOME="$(cat /home/homedir.dat 2>/dev/null || cat /home/buildhome.dat 2>/dev/null || echo /root)"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
NALA_WRAPPER="${HOME}/installation/nala_wrapper.sh"

UNIT="/etc/systemd/system/php-fpm.service"
TMP="/tmp/php-install-$$"

PHP_BIN="/usr/bin/php"
MAJOR_MINOR=""
PHP_PREFIX=""

usage() {
        cat <<EOF
Usage: $0 [--manifest FILE] [--version VERSION] [--extensions LIST] [--listen TARGET] [OPTIONS]

Optional:
  --manifest FILE         Path to PHP manifest file (default: ./manifests/default.manifest if present)
  --version VERSION       PHP version, e.g. 8.3 or 8.4 (overrides manifest PHP_VERSION)
  --extensions LIST       Comma-separated PHP extensions (overrides manifest PHP_EXTENSIONS)
  --listen TARGET         Unix socket (/run/php/php-fpm.sock) or TCP addr:port (127.0.0.1:9000)
  --cli-only              Install PHP CLI only (skip php-fpm daemon)
  -h, --help              Show help
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
log() { echo ""; echo "==> $*"; }
cleanup() { rm -rf "$TMP"; }

parse_manifest_defaults() {
        [ -n "$MANIFEST_FILE" ] || return 0
        [ -r "$MANIFEST_FILE" ] || die "Manifest file not readable: $MANIFEST_FILE"

        while IFS= read -r LINE || [ -n "$LINE" ]; do
                case "$LINE" in
                        ""|\#*) continue ;;
                esac
                KEY="${LINE%%=*}"
                VAL="${LINE#*=}"
                case "$KEY" in
                        PHP_VERSION)           [ -z "$PHP_VERSION" ] && PHP_VERSION="$VAL" ;;
                        PHP_EXTENSIONS)        [ -z "$EXTENSIONS" ] && EXTENSIONS="$VAL" ;;
                        PHP_LISTEN|PHP_SOCKET) [ -z "$FPM_LISTEN" ] && FPM_LISTEN="$VAL" ;;
                        PHP_USER)              [ -z "$FPM_USER" ] && FPM_USER="$VAL" ;;
                        PHP_GROUP)             [ -z "$FPM_GROUP" ] && FPM_GROUP="$VAL" ;;
                        PHP_INSTALL_COMPOSER)  [ -z "$INSTALL_COMPOSER" ] && INSTALL_COMPOSER="$VAL" ;;
                        PHP_WORKER_MB)         [ -z "$PHP_WORKER_MB" ] && PHP_WORKER_MB="$VAL" ;;
                esac
        done < "$MANIFEST_FILE"
}

validate_arguments() {
        CLI_VERSION=""
        CLI_EXTENSIONS=""
        CLI_LISTEN=""

        while [ "$#" -gt 0 ]; do
                case "$1" in
                        --manifest)        [ "$#" -ge 2 ] || die "Missing manifest argument."; MANIFEST_FILE="$2"; shift 2 ;;
                        --version)         [ "$#" -ge 2 ] || die "Missing version argument."; CLI_VERSION="$2"; shift 2 ;;
                        --extensions)      [ "$#" -ge 2 ] || die "Missing extensions argument."; CLI_EXTENSIONS="$2"; shift 2 ;;
                        --listen|--socket) [ "$#" -ge 2 ] || die "Missing listen argument."; CLI_LISTEN="$2"; shift 2 ;;
                        --cli-only)        CLI_ONLY=1; shift ;;
                        -h|--help)         usage; exit 0 ;;
                        *)                 usage >&2; die "Unknown argument: $1" ;;
                esac
        done

        if [ -z "$MANIFEST_FILE" ] && [ -r "${SCRIPT_DIR}/manifests/default.manifest" ]; then
                MANIFEST_FILE="${SCRIPT_DIR}/manifests/default.manifest"
        fi

        parse_manifest_defaults

        [ -n "$CLI_VERSION" ]    && PHP_VERSION="$CLI_VERSION"
        [ -n "$CLI_EXTENSIONS" ] && EXTENSIONS="$CLI_EXTENSIONS"
        [ -n "$CLI_LISTEN" ]     && FPM_LISTEN="$CLI_LISTEN"

        [ -n "$PHP_VERSION" ]      || die "--version (or PHP_VERSION in manifest) is required"
        [ -n "$FPM_LISTEN" ]       || FPM_LISTEN="/run/php/php-fpm.sock"
        [ -n "$FPM_USER" ]         || FPM_USER="www-data"
        [ -n "$FPM_GROUP" ]        || FPM_GROUP="www-data"
        [ -n "$INSTALL_COMPOSER" ] || INSTALL_COMPOSER=0
        [ -n "$PHP_WORKER_MB" ]    || PHP_WORKER_MB=64

        case "$PHP_VERSION" in
                *[!0-9.]*|.*|*.|*..*) die "Invalid PHP version: $PHP_VERSION" ;;
        esac
        MAJOR_MINOR="$(printf '%s' "$PHP_VERSION" | cut -d. -f1,2)"
        PHP_PREFIX="php${MAJOR_MINOR}"

        case "$FPM_LISTEN" in
                /*) ;;
                *:*) ;;
                *[!0-9]*|"") die "Invalid listen target: $FPM_LISTEN" ;;
                *) FPM_LISTEN="127.0.0.1:${FPM_LISTEN}" ;;
        esac
}
check_environment() {
        [ "$(id -u)" -eq 0 ] || die "Run as root."
        [ -x "$NALA_WRAPPER" ] || die "Missing nala_wrapper.sh: $NALA_WRAPPER"

        REQUIRED_CMDS="grep awk find mkdir chown chmod ln sed dpkg-query apt-cache wget"
        [ "$CLI_ONLY" -eq 0 ] && REQUIRED_CMDS="$REQUIRED_CMDS systemctl getent id groupadd useradd"

        for CMD in $REQUIRED_CMDS; do
                command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
        done

        if dpkg-query -W -f='${db:Status-Abbrev}' "${PHP_PREFIX}-cli" 2>/dev/null | grep -q '^ii'; then
                die "${PHP_PREFIX}-cli is already installed"
        fi
}

prepare_environment() {
        mkdir -p "$TMP"

        if [ "$CLI_ONLY" -eq 0 ]; then
                getent group "$FPM_GROUP" >/dev/null 2>&1 || groupadd --system "$FPM_GROUP"
                id "$FPM_USER" >/dev/null 2>&1 || useradd --system --gid "$FPM_GROUP" --home-dir /nonexistent --shell /usr/sbin/nologin "$FPM_USER"
        fi
}

ensure_php_repository() {
        if apt-cache show "${PHP_PREFIX}-cli" >/dev/null 2>&1; then
                log "${PHP_PREFIX} is already available in configured repositories"
                return 0
        fi

        [ -r /etc/os-release ] || die "Cannot detect OS: /etc/os-release missing"
        OS_ID="$(awk -F= '/^ID=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
        OS_CODENAME="$(awk -F= '/^VERSION_CODENAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
        [ -n "$OS_CODENAME" ] || die "Could not determine VERSION_CODENAME from /etc/os-release"

        case "$OS_ID" in
                debian)
                        log "Adding Ondrej Sury PHP repository for Debian ($OS_CODENAME)"
                        "$NALA_WRAPPER" install --no-install-recommends -y ca-certificates apt-transport-https
                        mkdir -p /usr/share/keyrings
                        SURY_SCHEME="https"
                        SURY_HOST="packages.sury.org"
                        SURY_URL="${SURY_SCHEME}://${SURY_HOST}/php"
                        wget -qO /usr/share/keyrings/deb.sury.org-php.gpg "${SURY_URL}/apt.gpg" ||
                                die "Failed to download Sury GPG key"
                        chmod 644 /usr/share/keyrings/deb.sury.org-php.gpg

                        cat > /etc/apt/sources.list.d/php.sources <<EOF
Types: deb
URIs: ${SURY_URL}
Suites: ${OS_CODENAME}
Components: main
Signed-By: /usr/share/keyrings/deb.sury.org-php.gpg
EOF
                        chmod 644 /etc/apt/sources.list.d/php.sources
                        ;;
                ubuntu)
                        log "Adding ppa:ondrej/php repository for Ubuntu ($OS_CODENAME)"
                        command -v add-apt-repository >/dev/null 2>&1 ||
                                "$NALA_WRAPPER" install --no-install-recommends -y software-properties-common
                        LC_ALL=C.UTF-8 add-apt-repository -y ppa:ondrej/php </dev/null ||
                                die "Failed to add ppa:ondrej/php"
                        ;;
                *)
                        die "Unsupported OS for automatic PHP repository setup: $OS_ID"
                        ;;
        esac

        DEBIAN_FRONTEND=noninteractive nala update </dev/null
        apt-cache show "${PHP_PREFIX}-cli" >/dev/null 2>&1 ||
                die "${PHP_PREFIX}-cli still not found after adding PHP repository"
}

install_packages() {
        log "Installing ${PHP_PREFIX} core and extensions via nala"

        PKGS="${PHP_PREFIX}-cli ${PHP_PREFIX}-common ${PHP_PREFIX}-mysql ${PHP_PREFIX}-mbstring ${PHP_PREFIX}-curl ${PHP_PREFIX}-xml ${PHP_PREFIX}-zip ${PHP_PREFIX}-bcmath ${PHP_PREFIX}-opcache"
        [ "$CLI_ONLY" -eq 0 ] && PKGS="$PKGS ${PHP_PREFIX}-fpm"

        if [ -n "$EXTENSIONS" ]; then
                OLD_IFS="$IFS"
                IFS=','
                for EXT in $EXTENSIONS; do
                        [ -n "$EXT" ] || continue
                        PKGS="$PKGS ${PHP_PREFIX}-${EXT}"
                done
                IFS="$OLD_IFS"
        fi

        "$NALA_WRAPPER" install --no-install-recommends -y $PKGS

        if [ "$CLI_ONLY" -eq 0 ]; then
                ln -sf "/usr/sbin/${PHP_PREFIX}-fpm" /usr/sbin/php-fpm
        fi
}
install_composer() {
        [ "$INSTALL_COMPOSER" -eq 1 ] || return 0
        log "Installing Composer"
        COMPOSER_SCHEME="https"
        SIG_HOST="composer.github.io"
        SETUP_HOST="getcomposer.org"
        EXPECTED_SIG="$(wget -qO - "${COMPOSER_SCHEME}://${SIG_HOST}/installer.sig")"
        wget -qO "$TMP/composer-setup.php" "${COMPOSER_SCHEME}://${SETUP_HOST}/installer"
        ACTUAL_SIG="$("$PHP_BIN" -r "echo hash_file('sha384', '$TMP/composer-setup.php');")"
        [ "$EXPECTED_SIG" = "$ACTUAL_SIG" ] || die "Composer installer signature mismatch"
        "$PHP_BIN" "$TMP/composer-setup.php" --install-dir=/usr/local/bin --filename=composer >/dev/null
}

resolve_auto_sizing() {
        MANIFEST_INI="$1"
        MANIFEST_FPM="$2"

        TOTAL_MB="$(awk '/^MemTotal:/ {printf "%d", $2 / 1024}' /proc/meminfo)"
        [ -n "$TOTAL_MB" ] && [ "$TOTAL_MB" -gt 0 ] || TOTAL_MB=1024

        if [ -s "$MANIFEST_INI" ] && grep -qE '^opcache\.memory_consumption[[:space:]]*=[[:space:]]*auto$' "$MANIFEST_INI"; then
                OPCACHE_MB=$((TOTAL_MB / 10))
                [ "$OPCACHE_MB" -lt 64 ] && OPCACHE_MB=64
                [ "$OPCACHE_MB" -gt 512 ] && OPCACHE_MB=512
                sed -i "s|^opcache\.memory_consumption[[:space:]]*=[[:space:]]*auto$|opcache.memory_consumption = ${OPCACHE_MB}|" "$MANIFEST_INI"
        fi

        if [ -s "$MANIFEST_FPM" ] && grep -q '^pm\.max_children=auto$' "$MANIFEST_FPM"; then
                RESERVE_MB=$((TOTAL_MB / 4))
                [ "$RESERVE_MB" -lt 256 ] && RESERVE_MB=256

                AVAIL_MB=$((TOTAL_MB - RESERVE_MB))
                [ "$AVAIL_MB" -lt 128 ] && AVAIL_MB=128

                MAX_CHILDREN=$((AVAIL_MB / PHP_WORKER_MB))
                [ "$MAX_CHILDREN" -lt 2 ] && MAX_CHILDREN=2

                START_SERVERS=$((MAX_CHILDREN / 4))
                [ "$START_SERVERS" -lt 1 ] && START_SERVERS=1

                MIN_SPARE=$((MAX_CHILDREN / 6))
                [ "$MIN_SPARE" -lt 1 ] && MIN_SPARE=1

                MAX_SPARE=$((MAX_CHILDREN / 2))
                [ "$MAX_SPARE" -lt "$START_SERVERS" ] && MAX_SPARE=$START_SERVERS

                log "Auto-sized PHP-FPM pool for ${TOTAL_MB}MB RAM: max_children=${MAX_CHILDREN}, start=${START_SERVERS}, min_spare=${MIN_SPARE}, max_spare=${MAX_SPARE}"

                sed -i "s|^pm\.max_children=auto$|pm.max_children=${MAX_CHILDREN}|" "$MANIFEST_FPM"
                grep -q '^pm\.start_servers=' "$MANIFEST_FPM"     || printf 'pm.start_servers=%s\n' "$START_SERVERS" >> "$MANIFEST_FPM"
                grep -q '^pm\.min_spare_servers=' "$MANIFEST_FPM" || printf 'pm.min_spare_servers=%s\n' "$MIN_SPARE" >> "$MANIFEST_FPM"
                grep -q '^pm\.max_spare_servers=' "$MANIFEST_FPM" || printf 'pm.max_spare_servers=%s\n' "$MAX_SPARE" >> "$MANIFEST_FPM"
        fi
}
configure_software() {
        log "Configuring PHP and PHP-FPM"

        if [ "$CLI_ONLY" -eq 0 ]; then
                POOL_CONF="/etc/php/${MAJOR_MINOR}/fpm/pool.d/www.conf"
                [ -f "$POOL_CONF" ] || die "Missing FPM pool configuration: $POOL_CONF"

                sed -i "s|^user = .*|user = ${FPM_USER}|" "$POOL_CONF"
                sed -i "s|^group = .*|group = ${FPM_GROUP}|" "$POOL_CONF"
                sed -i "s|^listen = .*|listen = ${FPM_LISTEN}|" "$POOL_CONF"

                case "$FPM_LISTEN" in
                        /*)
                                SOCK_DIR="$(dirname "$FPM_LISTEN")"
                                mkdir -p "$SOCK_DIR"
                                chown "$FPM_USER:$FPM_GROUP" "$SOCK_DIR"
                                sed -i "s|^listen\.owner = .*|listen.owner = ${FPM_USER}|" "$POOL_CONF"
                                sed -i "s|^listen\.group = .*|listen.group = ${FPM_GROUP}|" "$POOL_CONF"
                                ;;
                        *)
                                sed -i 's/^[[:space:]]*\(listen\.\(owner\|group\|mode\)[[:space:]]*=\)/;\1/' "$POOL_CONF"
                                ;;
                esac
        fi

        [ -n "$MANIFEST_FILE" ] || return 0

        MANIFEST_INI="$TMP/99-manifest.ini"
        MANIFEST_FPM="$TMP/manifest-fpm.kv"
        : > "$MANIFEST_INI"
        : > "$MANIFEST_FPM"

        while IFS= read -r LINE || [ -n "$LINE" ]; do
                case "$LINE" in
                        ""|\#*) continue ;;
                        ini.*)
                                KV="${LINE#ini.}"
                                printf '%s = %s\n' "${KV%%=*}" "${KV#*=}" >> "$MANIFEST_INI"
                                ;;
                        fpm.*)
                                printf '%s\n' "${LINE#fpm.}" >> "$MANIFEST_FPM"
                                ;;
                esac
        done < "$MANIFEST_FILE"

        resolve_auto_sizing "$MANIFEST_INI" "$MANIFEST_FPM"

        if [ -s "$MANIFEST_INI" ]; then
                for SAPI in cli fpm; do
                        TARGET_DIR="/etc/php/${MAJOR_MINOR}/${SAPI}/conf.d"
                        if [ -d "$TARGET_DIR" ]; then
                                cp "$MANIFEST_INI" "${TARGET_DIR}/99-manifest.ini"
                                chmod 644 "${TARGET_DIR}/99-manifest.ini"
                        fi
                done
        fi

        if [ "$CLI_ONLY" -eq 0 ] && [ -s "$MANIFEST_FPM" ]; then
                while IFS= read -r KV || [ -n "$KV" ]; do
                        K="${KV%%=*}"
                        V="${KV#*=}"
                        if grep -qE "^[;[:space:]]*${K}[[:space:]]*=" "$POOL_CONF"; then
                                sed -i "s|^[;[:space:]]*${K}[[:space:]]*=.*|${K} = ${V}|" "$POOL_CONF"
                        else
                                printf '%s = %s\n' "$K" "$V" >> "$POOL_CONF"
                        fi
                done < "$MANIFEST_FPM"
        fi
}

activate_services() {
        [ "$CLI_ONLY" -eq 0 ] || return 0

        log "Enabling and starting ${PHP_PREFIX}-fpm"
        systemctl enable "${PHP_PREFIX}-fpm.service" || die "Failed to enable ${PHP_PREFIX}-fpm.service"
        ln -sf "/lib/systemd/system/${PHP_PREFIX}-fpm.service" "$UNIT"
        systemctl daemon-reload

        if ! systemctl restart "${PHP_PREFIX}-fpm.service"; then
                journalctl -u "${PHP_PREFIX}-fpm.service" -n 50 --no-pager >&2
                die "PHP-FPM failed to start."
        fi
}

verify_installation() {
        log "Verifying PHP installation"
        "$PHP_BIN" -v
        "$PHP_BIN" -m

        if [ "$CLI_ONLY" -eq 0 ]; then
                systemctl is-active --quiet "${PHP_PREFIX}-fpm.service" || die "${PHP_PREFIX}-fpm.service is not active."
                case "$FPM_LISTEN" in
                        /*)
                                [ -S "$FPM_LISTEN" ] || die "PHP-FPM socket not found: $FPM_LISTEN"
                                ;;
                        *)
                                TCP_PORT="${FPM_LISTEN##*:}"
                                if command -v ss >/dev/null 2>&1; then
                                        ss -tln | grep -qE ":${TCP_PORT}[[:space:]]" || die "PHP-FPM not listening on $FPM_LISTEN"
                                fi
                                ;;
                esac
                echo "PHP (${PHP_PREFIX}) ready on $FPM_LISTEN"
        else
                echo "PHP CLI (${PHP_PREFIX}) ready."
        fi
}

trap cleanup 0
trap 'exit 1' HUP INT TERM

validate_arguments "$@"
check_environment
prepare_environment
ensure_php_repository
install_packages
install_composer
configure_software
activate_services
verify_installation

