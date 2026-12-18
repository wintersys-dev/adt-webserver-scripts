Here is a complete, cache-free pluggable PHP installer (InstallPHP.sh) with source and nala backend drivers, plus modular extension drivers (extensions/<name>.sh) so you can compile or install only the exact extensions each server needs.
It mirrors your MariaDB installer's layout (/opt/php/releases, /opt/php/current, /usr/bin/php, /usr/sbin/php-fpm, /etc/php/..., and Type=notify systemd integration) so Nginx, Apache, and Composer treat it identically to Debian's packaged PHP.

Directory Layout

Show Code
Download diagram SVG

1. InstallPHP.sh (Main Entrypoint)

sh
#!/bin/sh
set -eu

# ==================================================
# PHP Pluggable Installer (source | nala) + Modular Extensions
# ==================================================

DRIVER="source"
PHP_VERSION=""
EXTENSIONS=""
CLI_ONLY=0
FPM_USER="www-data"
FPM_GROUP="www-data"
FPM_SOCKET="/run/php/php-fpm.sock"

HOME="$(cat /home/homedir.dat 2>/dev/null || cat /home/buildhome.dat 2>/dev/null || echo /root)"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${SCRIPT_DIR}/drivers"
EXT_DIR="${SCRIPT_DIR}/extensions"

CONFIGDIR="/etc/php"
SCANDIR="${CONFIGDIR}/conf.d"
UNIT="/etc/systemd/system/php-fpm.service"
TMP="/tmp/php-install-$$"

ARCH=""
PHP_BIN=""
PHPIZE_BIN=""
PHP_CONFIG_BIN=""
PHP_FPM_BIN=""
MAJOR_MINOR=""

usage() {
        cat <<EOF
Usage: $0 [--driver source|nala] [--version VERSION] [--extensions ext1,ext2] [OPTIONS]

Optional:
  --driver DRIVER         Installation backend: source, nala (default: source)
  --version VERSION       PHP version (e.g. 8.3.14; required for source, optional for nala)
  --extensions LIST       Comma-separated extension drivers (e.g. gd,intl,redis,imagick)
  --cli-only              Install PHP CLI only (skip php-fpm daemon)
  --socket PATH           PHP-FPM Unix socket path (default: /run/php/php-fpm.sock)
  -h, --help              Show help
EOF
}

die() { echo "ERROR: $*" >&2; exit 1; }
log() { echo ""; echo "==> $*"; }
cleanup() { rm -rf "$TMP"; }

validate_arguments() {
        while [ "$#" -gt 0 ]; do
                case "$1" in
                        --driver)     [ "$#" -ge 2 ] || die "Missing driver argument."; DRIVER="$2"; shift 2 ;;
                        --version)    [ "$#" -ge 2 ] || die "Missing version argument."; PHP_VERSION="$2"; shift 2 ;;
                        --extensions) [ "$#" -ge 2 ] || die "Missing extensions argument."; EXTENSIONS="$2"; shift 2 ;;
                        --cli-only)   CLI_ONLY=1; shift ;;
                        --socket)     [ "$#" -ge 2 ] || die "Missing socket argument."; FPM_SOCKET="$2"; shift 2 ;;
                        -h|--help)    usage; exit 0 ;;
                        *)            usage >&2; die "Unknown argument: $1" ;;
                esac
        done

        case "$DRIVER" in
                source|nala) ;;
                *) die "Unsupported driver: $DRIVER (expected: source, nala)" ;;
        esac

        if [ -n "$PHP_VERSION" ]; then
                case "$PHP_VERSION" in
                        *[!0-9.]*|.*|*.|*..*) die "Invalid PHP version." ;;
                esac
                MAJOR_MINOR="$(printf '%s' "$PHP_VERSION" | cut -d. -f1,2)"
        fi
}

check_environment() {
        [ "$(id -u)" -eq 0 ] || die "Run as root."

        ARCH="$(uname -m)"
        case "$ARCH" in
                x86_64|aarch64) ;;
                *) die "Unsupported architecture: $ARCH" ;;
        esac

        [ -r "${DRIVER_DIR}/${DRIVER}.sh" ] || die "Driver file not found: ${DRIVER_DIR}/${DRIVER}.sh"
        . "${DRIVER_DIR}/${DRIVER}.sh"

        if [ -n "$EXTENSIONS" ]; then
                OLD_IFS="$IFS"
                IFS=','
                for EXT in $EXTENSIONS; do
                        [ -n "$EXT" ] || continue
                        [ -r "${EXT_DIR}/${EXT}.sh" ] || die "Extension driver not found: ${EXT_DIR}/${EXT}.sh"
                done
                IFS="$OLD_IFS"
        fi
}

check_dependencies() {
        REQUIRED_CMDS="grep awk find mkdir chown chmod ln sed"
        [ "$CLI_ONLY" -eq 0 ] && REQUIRED_CMDS="$REQUIRED_CMDS systemctl getent id groupadd useradd"

        for CMD in $REQUIRED_CMDS; do
                command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
        done

        driver_check_dependencies
}

check_existing_installation() {
        log "Checking for existing PHP installations (driver: $DRIVER)"
        driver_check_existing
}

prepare_environment() {
        mkdir -p "$TMP" "$CONFIGDIR" "$SCANDIR"

        if [ "$CLI_ONLY" -eq 0 ]; then
                getent group "$FPM_GROUP" >/dev/null 2>&1 || groupadd --system "$FPM_GROUP"
                id "$FPM_USER" >/dev/null 2>&1 || useradd --system --gid "$FPM_GROUP" --home-dir /nonexistent --shell /usr/sbin/nologin "$FPM_USER"
        fi
}

acquire_software()  { driver_acquire_software; }
install_software()  { driver_install_software; }

install_extensions() {
        [ -n "$EXTENSIONS" ] || return 0
        log "Installing PHP extensions: $EXTENSIONS"

        OLD_IFS="$IFS"
        IFS=','
        for EXT in $EXTENSIONS; do
                [ -n "$EXT" ] || continue
                log "Building/installing extension: $EXT (driver: $DRIVER)"
                (
                        . "${EXT_DIR}/${EXT}.sh"
                        if [ "$DRIVER" = "source" ]; then
                                ext_install_source
                        else
                                ext_install_nala
                        fi
                )
        done
        IFS="$OLD_IFS"
}

configure_software() {
        log "Writing shared PHP configuration"
        driver_configure_backend
}

register_services() {
        [ "$CLI_ONLY" -eq 0 ] || return 0
        driver_register_services
        systemctl daemon-reload
        systemctl enable php-fpm.service || die "Failed to enable php-fpm.service."
}

activate_services() {
        [ "$CLI_ONLY" -eq 0 ] || return 0

        log "Starting PHP-FPM"
        if ! systemctl restart php-fpm.service; then
                journalctl -u php-fpm.service -n 50 --no-pager >&2
                die "PHP-FPM failed to start."
        fi
}

verify_installation() {
        log "Verifying PHP installation (driver: $DRIVER)"
        "$PHP_BIN" -v
        "$PHP_BIN" -m

        if [ "$CLI_ONLY" -eq 0 ]; then
                systemctl is-active --quiet php-fpm.service || die "php-fpm.service is not active."
                [ -S "$FPM_SOCKET" ] || die "PHP-FPM socket not found: $FPM_SOCKET"
                echo "PHP ($DRIVER) ready with socket $FPM_SOCKET"
        else
                echo "PHP CLI ($DRIVER) ready."
        fi
}

trap cleanup 0
trap 'exit 1' HUP INT TERM

validate_arguments "$@"
check_environment
check_dependencies
check_existing_installation
prepare_environment
acquire_software
install_software
install_extensions
configure_software
register_services
activate_services
verify_installation
Use code with caution.

2. Core Backend Drivers (drivers/source.sh & drivers/nala.sh)


drivers/source.sh

Compiles core PHP with opcache, pdo_mysql, mysqli, mbstring, curl, openssl, zip, bcmath, xml, sockets, pcntl, exif, and systemd (Type=notify) support:
sh
BASE="/opt/php"
RELEASES="$BASE/releases"
CURRENT="$BASE/current"
PHP_BIN="/usr/bin/php"
PHPIZE_BIN="/usr/bin/phpize"
PHP_CONFIG_BIN="/usr/bin/php-config"
PHP_FPM_BIN="/usr/sbin/php-fpm"
NALA_WRAPPER="${HOME}/installation/nala_wrapper.sh"

driver_check_dependencies() {
        [ -n "$PHP_VERSION" ] || die "--version is required for --driver source"
        for CMD in wget tar sha256sum nproc make gcc; do
                command -v "$CMD" >/dev/null 2>&1 || die "Missing dependency: $CMD"
        done

        RELEASE_NAME="php-${PHP_VERSION}"
        RELEASE_DIR="$RELEASES/$RELEASE_NAME"
        ARCHIVE="${RELEASE_NAME}.tar.xz"
        URL="https://php.net{ARCHIVE}"
        SHA_URL="https://php.net{PHP_VERSION}"
}

driver_check_existing() {
        [ ! -e "$CURRENT" ] && [ ! -L "$CURRENT" ] || die "Existing installation: $CURRENT"
        [ "$CLI_ONLY" -eq 1 ] || [ ! -e "$UNIT" ] || die "Existing service: $UNIT"
}

driver_acquire_software() {
        log "Installing core PHP build dependencies"
        BUILD_PKGS="pkg-config build-essential autoconf bison re2c libxml2-dev libsqlite3-dev libssl-dev libcurl4-openssl-dev libonig-dev libzip-dev zlib1g-dev libsystemd-dev"
        if [ -x "$NALA_WRAPPER" ]; then
                "$NALA_WRAPPER" --cache-type none install -y $BUILD_PKGS
        else
                DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq $BUILD_PKGS
        fi

        log "Downloading $ARCHIVE and verifying SHA256"
        wget -q -O "$TMP/release.json" "$SHA_URL" || die "Failed to fetch PHP release metadata"
        EXPECTED_SHA="$(awk -v f="$ARCHIVE" -F'"' '{for(i=1;i<=NF;i++){if($i==f){for(j=i;j<=NF;j++){if($j=="sha256"){print $(j+2); exit}}}}}' "$TMP/release.json")"
        [ -n "$EXPECTED_SHA" ] || die "Could not extract SHA256 checksum for $ARCHIVE"

        wget -q -O "$TMP/$ARCHIVE" "$URL" || die "Download failed: $URL"
        printf '%s  %s\n' "$EXPECTED_SHA" "$TMP/$ARCHIVE" | sha256sum -c - || die "SHA256 verification failed"
}

driver_install_software() {
        log "Extracting and compiling PHP ${PHP_VERSION}"
        tar -xJf "$TMP/$ARCHIVE" -C "$TMP"
        SRC_DIR="$TMP/$RELEASE_NAME"

        FPM_FLAGS=""
        if [ "$CLI_ONLY" -eq 0 ]; then
                FPM_FLAGS="--enable-fpm --with-fpm-user=${FPM_USER} --with-fpm-group=${FPM_GROUP} --with-fpm-systemd"
        fi

        (
                cd "$SRC_DIR"
                ./configure \
                        --prefix="$RELEASE_DIR" \
                        --with-config-file-path="$CONFIGDIR" \
                        --with-config-file-scan-dir="$SCANDIR" \
                        $FPM_FLAGS \
                        --enable-opcache \
                        --enable-mbstring \
                        --enable-bcmath \
                        --enable-sockets \
                        --enable-pcntl \
                        --enable-exif \
                        --with-curl \
                        --with-openssl \
                        --with-zlib \
                        --with-zip \
                        --with-pdo-mysql=mysqlnd \
                        --with-mysqli=mysqlnd

                make -j"$(nproc)"
                make install
        )

        cp "$SRC_DIR/php.ini-production" "$CONFIGDIR/php.ini"
        ln -sfn "$RELEASE_DIR" "$CURRENT"

        ln -sf "$CURRENT/bin/php" /usr/bin/php
        ln -sf "$CURRENT/bin/phpize" /usr/bin/phpize
        ln -sf "$CURRENT/bin/php-config" /usr/bin/php-config
        ln -sf "$CURRENT/bin/pecl" /usr/bin/pecl
        ln -sf "$CURRENT/bin/phar.phar" /usr/bin/phar

        if [ "$CLI_ONLY" -eq 0 ]; then
                ln -sf "$CURRENT/sbin/php-fpm" /usr/sbin/php-fpm
                ln -sf "$CURRENT/sbin/php-fpm" "/usr/sbin/php-fpm${MAJOR_MINOR}"
        fi
}

driver_configure_backend() {
        cat > "$SCANDIR/10-opcache.ini" <<'EOF'
zend_extension=opcache.so
opcache.enable=1
opcache.memory_consumption=128
opcache.interned_strings_buffer=16
opcache.max_accelerated_files=10000
opcache.validate_timestamps=1
opcache.revalidate_freq=2
EOF

        [ "$CLI_ONLY" -eq 0 ] || return 0

        mkdir -p "$CURRENT/etc/php-fpm.d" /run/php /var/log/php
        chown -R "$FPM_USER:$FPM_GROUP" /run/php /var/log/php

        cat > "$CURRENT/etc/php-fpm.conf" <<EOF
[global]
pid = /run/php/php-fpm.pid
error_log = /var/log/php/php-fpm.log
include = $CURRENT/etc/php-fpm.d/*.conf
EOF

        cat > "$CURRENT/etc/php-fpm.d/www.conf" <<EOF
[www]
user = $FPM_USER
group = $FPM_GROUP
listen = $FPM_SOCKET
listen.owner = $FPM_USER
listen.group = $FPM_GROUP
listen.mode = 0660
pm = dynamic
pm.max_children = 10
pm.start_servers = 2
pm.min_spare_servers = 1
pm.max_spare_servers = 3
EOF
}

driver_register_services() {
        cat > "$UNIT" <<EOF
[Unit]
Description=The PHP FastCGI Process Manager
After=network.target

[Service]
Type=notify
PIDFile=/run/php/php-fpm.pid
RuntimeDirectory=php
RuntimeDirectoryMode=0755
ExecStart=/usr/sbin/php-fpm --nodaemonize --fpm-config $CURRENT/etc/php-fpm.conf
ExecReload=/bin/kill -USR2 \$MAINPID
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
Alias=php${MAJOR_MINOR}-fpm.service
EOF
        chmod 644 "$UNIT"
}
Use code with caution.

drivers/nala.sh

sh
NALA_WRAPPER="${HOME}/installation/nala_wrapper.sh"
PHP_BIN="/usr/bin/php"
PHPIZE_BIN="/usr/bin/phpize"
PHP_CONFIG_BIN="/usr/bin/php-config"

driver_check_dependencies() {
        [ -x "$NALA_WRAPPER" ] || die "Missing nala_wrapper.sh: $NALA_WRAPPER"
        command -v dpkg-query >/dev/null 2>&1 || die "Missing dpkg-query"
        PHP_PREFIX="php${MAJOR_MINOR}"
        PHP_FPM_BIN="/usr/sbin/${PHP_PREFIX}-fpm"
}

driver_check_existing() {
        if dpkg-query -W -f='${db:Status-Abbrev}' "${PHP_PREFIX}-cli" 2>/dev/null | grep -q '^ii'; then
                die "${PHP_PREFIX}-cli is already installed"
        fi
}

driver_acquire_software() { :; }

driver_install_software() {
        PKGS="${PHP_PREFIX}-cli ${PHP_PREFIX}-common ${PHP_PREFIX}-mysql ${PHP_PREFIX}-mbstring ${PHP_PREFIX}-curl ${PHP_PREFIX}-xml ${PHP_PREFIX}-zip ${PHP_PREFIX}-bcmath ${PHP_PREFIX}-opcache"
        [ "$CLI_ONLY" -eq 0 ] && PKGS="$PKGS ${PHP_PREFIX}-fpm"

        "$NALA_WRAPPER" --cache-type none --machine-type webserver install -y $PKGS
        [ "$CLI_ONLY" -eq 0 ] && ln -sf "$PHP_FPM_BIN" /usr/sbin/php-fpm
}

driver_configure_backend() {
        [ "$CLI_ONLY" -eq 0 ] || return 0
        POOL_CONF="/etc/php/${MAJOR_MINOR}/fpm/pool.d/www.conf"
        [ -f "$POOL_CONF" ] && sed -i "s|^listen = .*|listen = ${FPM_SOCKET}|" "$POOL_CONF"
}

driver_register_services() {
        systemctl enable "${PHP_PREFIX}-fpm.service"
        ln -sf "/lib/systemd/system/${PHP_PREFIX}-fpm.service" "$UNIT"
}
Use code with caution.

3. Modular Extension Drivers (extensions/*.sh)

Each extension driver exposes two functions (ext_install_source and ext_install_nala) so the same --extensions flag works with both drivers.

extensions/redis.sh (PECL extension)

sh
ext_install_source() {
        printf '\n' | /usr/bin/pecl install redis
        printf 'extension=redis.so\n' > "${SCANDIR}/20-redis.ini"
}

ext_install_nala() {
        "$NALA_WRAPPER" --cache-type none --machine-type webserver install -y "${PHP_PREFIX}-redis"
}
Use code with caution.

extensions/imagick.sh (PECL + native library)

sh
ext_install_source() {
        "$NALA_WRAPPER" --cache-type none install -y libmagickwand-dev
        printf '\n' | /usr/bin/pecl install imagick
        printf 'extension=imagick.so\n' > "${SCANDIR}/20-imagick.ini"
}

ext_install_nala() {
        "$NALA_WRAPPER" --cache-type none --machine-type webserver install -y "${PHP_PREFIX}-imagick"
}
Use code with caution.

extensions/gd.sh (Built-in PHP source extension compiled via phpize)

sh
ext_install_source() {
        "$NALA_WRAPPER" --cache-type none install -y libpng-dev libjpeg-dev libwebp-dev libfreetype6-dev
        (
                cd "$TMP/php-${PHP_VERSION}/ext/gd"
                /usr/bin/phpize
                ./configure --with-php-config=/usr/bin/php-config --with-jpeg --with-webp --with-freetype
                make -j"$(nproc)"
                make install
        )
        printf 'extension=gd.so\n' > "${SCANDIR}/20-gd.ini"
}

ext_install_nala() {
        "$NALA_WRAPPER" --cache-type none --machine-type webserver install -y "${PHP_PREFIX}-gd"
}
Use code with caution.

extensions/intl.sh (Built-in PHP source extension compiled via phpize)

sh
ext_install_source() {
        "$NALA_WRAPPER" --cache-type none install -y libicu-dev g++
        (
                cd "$TMP/php-${PHP_VERSION}/ext/intl"
                /usr/bin/phpize
                ./configure --with-php-config=/usr/bin/php-config
                make -j"$(nproc)"
                make install
        )
        printf 'extension=intl.so\n' > "${SCANDIR}/20-intl.ini"
}

ext_install_nala() {
        "$NALA_WRAPPER" --cache-type none --machine-type webserver install -y "${PHP_PREFIX}-intl"
}
Use code with caution.

Example Usage

sh
# Build PHP 8.3.14 from source with GD, Intl, Redis, and Imagick as drop-in FPM replacement
./InstallPHP.sh --driver source --version 8.3.14 --extensions gd,intl,redis,imagick

# Install the exact same setup via nala packages instead
./InstallPHP.sh --driver nala --version 8.3 --extensions gd,intl,redis,imagick
Use code with caution.
If you'd like, I can:
• Add additional extension drivers (such as sodium, apcu, pgsql, soap, or imap).
• Add a post-build cleanup step to drivers/source.sh that removes -dev header packages after compilation so production web servers keep a minimal footprint.
