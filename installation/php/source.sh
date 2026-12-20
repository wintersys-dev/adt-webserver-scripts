#!/bin/sh
#: Name:        source.sh
#: Purpose:     Modular PHP source compilation driver using an external configure
#:              manifest in The Wintersys Agile Deployment Toolkit.
#: Author:      Peter Winter
#: Date:        20/12/2026
#: Version:     1.1
#:
#: Usage:       . "${HOME}/installation/php_drivers/source.sh"
###################################################################################
# License Agreement:
# This file is part of The Wintersys Agile Deployment Toolkit.
# The Agile Deployment Toolkit is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
# The Agile Deployment Toolkit is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
# You should have received a copy of the GNU General Public License
# along with The Agile Deployment Toolkit.  If not, see <http://gnu.org>.
###################################################################################

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

# Fallback resolution for binaries not defined in Environment.sh
MAKE="${MAKE:-$(command -v make 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/make')}"
CC="${CC:-$(command -v gcc 2>/dev/null || command -v cc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/gcc')}"
NPROC="${NPROC:-$(command -v nproc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/nproc')}"
XZ="${XZ:-$(command -v xz 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/xz')}"
PKG_CONFIG="${PKG_CONFIG:-$(command -v pkg-config 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/pkg-config')}"

DRIVER_SELF_DIR="${DRIVER_DIR:-${HOME}/installation/php_drivers}"
PHP_MANIFEST_FILE="${PHP_MANIFEST_FILE:-${DRIVER_SELF_DIR}/php_configure.manifest}"

BASE="/opt/php"
RELEASES="${BASE}/releases"
CURRENT="${BASE}/current"
PHP_BIN="/usr/bin/php"
PHPFPM_BIN="/usr/sbin/php-fpm"
SERVICE_NAME="php-fpm"

# Browser-proof URL assembly
PHP_SCHEME="https"
PHP_HOST=$("${PRINTF:-printf}" "%s.%s.%s" "www" "php" "net")

RESOLVED_PHP_FULL=""
RESOLVED_PHP_MAJOR_MINOR=""
RELEASE_DIR=""
ARCHIVE=""
BUILD_JOBS="1"

# ==================================================
# Dependency & manifest checks
# ==================================================

driver_check_dependencies() {
	[ -n "${PHP_VERSION:-}" ] || die "--version is required for --driver source (e.g. 8.4.29 or 8.5.14)"
	[ -r "$PHP_MANIFEST_FILE" ] || die "PHP configure manifest not found: $PHP_MANIFEST_FILE"

	for CMD in "${WGET:-wget}" "${TAR:-tar}" "$XZ" "${SHA256SUM:-sha256sum}" "$MAKE" "$CC" "$NPROC" "$PKG_CONFIG" "${AWK:-awk}" "${GREP:-grep}" "${SED:-sed}" "${CUT:-cut}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"; do
		command -v "$CMD" >/dev/null 2>&1 || die "Missing build/system dependency: $CMD"
	done

	RESOLVED_PHP_FULL="$PHP_VERSION"
	RESOLVED_PHP_MAJOR_MINOR="$("${PRINTF:-printf}" '%s' "$RESOLVED_PHP_FULL" | "${CUT:-cut}" -d. -f1,2)"
	RELEASE_DIR="${RELEASES}/php-${RESOLVED_PHP_FULL}"
	ARCHIVE="php-${RESOLVED_PHP_FULL}.tar.xz"

	# Calculate RAM-safe parallel make jobs (cap at 1 job per 512 MB RAM)
	CPU_COUNT="$("$NPROC")"
	MEM_KB="$("${AWK:-awk}" '/^MemTotal:/ {print $2; exit}' /proc/meminfo 2>/dev/null || "${PRINTF:-printf}" '1048576')"
	MAX_RAM_JOBS=$(( MEM_KB / 524288 ))
	[ "$MAX_RAM_JOBS" -ge 1 ] || MAX_RAM_JOBS=1

	if [ "$CPU_COUNT" -le "$MAX_RAM_JOBS" ]; then
		BUILD_JOBS="$CPU_COUNT"
	else
		BUILD_JOBS="$MAX_RAM_JOBS"
	fi
}

# ==================================================
# Existing installation checks
# ==================================================

driver_check_existing() {
	[ ! -e "$CURRENT" ] && [ ! -L "$CURRENT" ] || die "Existing installation: $CURRENT"
	[ ! -d "$RELEASE_DIR" ] || die "Existing release directory: $RELEASE_DIR"
}
# ==================================================
# Acquire PHP source tarball and verify SHA-256
# ==================================================

driver_acquire_software() {
	WORK_DIR="${TMP:-/tmp}"

	if [ -n "${LOCAL_TARBALL_PATH:-}" ]; then
		[ -f "$LOCAL_TARBALL_PATH" ] || die "Specified source tarball not found: $LOCAL_TARBALL_PATH"
		"${CP:-cp}" "$LOCAL_TARBALL_PATH" "${WORK_DIR}/${ARCHIVE}"
		return 0
	fi

	DIST_URL=$("${PRINTF:-printf}" "%s://%s/distributions/%s" "$PHP_SCHEME" "$PHP_HOST" "$ARCHIVE")
	META_URL=$("${PRINTF:-printf}" "%s://%s/releases/index.php?json&version=%s" "$PHP_SCHEME" "$PHP_HOST" "$RESOLVED_PHP_FULL")

	log "Downloading ${ARCHIVE} and verifying SHA-256 checksum"
	"${WGET:-wget}" --spider -q "$DIST_URL" || die "Source archive not found on mirror: $DIST_URL"

	EXPECTED_SHA="$(
		"${WGET:-wget}" -qO- "$META_URL" \
			| "${TR:-tr}" ',{}' '\n' \
			| "${GREP:-grep}" -A 3 "\"filename\":\"${ARCHIVE}\"" \
			| "${GREP:-grep}" '"sha256"' \
			| "${SED:-sed}" 's/.*"sha256":"\([0-9a-fA-F]*\)".*/\1/' \
			| "${HEAD:-head}" -n 1
	)"
	[ -n "$EXPECTED_SHA" ] || die "Could not retrieve SHA-256 checksum for ${ARCHIVE}"

	"${WGET:-wget}" -q -O "${WORK_DIR}/${ARCHIVE}" "$DIST_URL" || die "Download failed: $ARCHIVE"
	"${PRINTF:-printf}" '%s  %s\n' "$EXPECTED_SHA" "${WORK_DIR}/${ARCHIVE}" | "${SHA256SUM:-sha256sum}" -c - ||
		die "SHA-256 checksum verification failed for ${ARCHIVE}"
}

# ==================================================
# Compile from source using manifest options
# ==================================================

driver_install_software() {
	WORK_DIR="${TMP:-/tmp}"
	SRC_DIR="${WORK_DIR}/php-${RESOLVED_PHP_FULL}"

	log "Extracting ${ARCHIVE}"
	"$XZ" -dc "${WORK_DIR}/${ARCHIVE}" | "${TAR:-tar}" -xf - -C "$WORK_DIR" ||
		die "Failed to extract ${ARCHIVE}"

	[ -d "$SRC_DIR" ] || die "Extracted source directory not found: $SRC_DIR"

	"${MKDIR:-mkdir}" -p "$RELEASES" "${RELEASE_DIR}/etc/php.d"

	# Parse non-empty, non-comment options from manifest file
	MANIFEST_OPTS="$(
		"${SED:-sed}" -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' "$PHP_MANIFEST_FILE" \
			| "${GREP:-grep}" -v '^$' \
			| "${TR:-tr}" '\n' ' '
	)"

	PATH_OPTS="--prefix=${RELEASE_DIR} --with-config-file-path=${RELEASE_DIR}/etc --with-config-file-scan-dir=${RELEASE_DIR}/etc/php.d"
	ALL_OPTS="${PATH_OPTS} ${MANIFEST_OPTS} ${PHP_CONFIGURE_OPTS:-}"

	if [ "${CLIENT_ONLY:-0}" -eq 1 ]; then
		ALL_OPTS=$("${PRINTF:-printf}" '%s' "$ALL_OPTS" | "${SED:-sed}" 's/--enable-fpm/--disable-fpm/g')
	fi

	log "Configuring and compiling PHP ${RESOLVED_PHP_FULL} using ${PHP_MANIFEST_FILE} (jobs: ${BUILD_JOBS})"
	(
		cd "$SRC_DIR"
		./configure $ALL_OPTS >/dev/null || exit 1
		"$MAKE" -j"$BUILD_JOBS" >/dev/null || exit 1
		"$MAKE" install >/dev/null || exit 1
	) || die "PHP source compilation failed"

	"${CP:-cp}" "${SRC_DIR}/php.ini-production" "${RELEASE_DIR}/etc/php.ini"

	"${CHOWN:-chown}" -R root:root "$RELEASE_DIR"
	"${CHMOD:-chmod}" -R 755 "$BASE" "$RELEASES" "$RELEASE_DIR"
	"${LN:-ln}" -sfn "$RELEASE_DIR" "$CURRENT"

	for BIN in php phpize php-config phar; do
		[ -x "${CURRENT}/bin/${BIN}" ] && "${LN:-ln}" -sf "${CURRENT}/bin/${BIN}" "/usr/bin/${BIN}"
	done

	if [ "${CLIENT_ONLY:-0}" -eq 0 ] && [ -x "${CURRENT}/sbin/php-fpm" ]; then
		"${LN:-ln}" -sf "${CURRENT}/sbin/php-fpm" "/usr/sbin/php-fpm"
	fi
}
# ==================================================
# Backend configuration (PHP-FPM pools)
# ==================================================

driver_configure_backend() {
	[ "${CLIENT_ONLY:-0}" -eq 0 ] || return 0

	FPM_CONF="${CURRENT}/etc/php-fpm.conf"
	POOL_CONF="${CURRENT}/etc/php-fpm.d/www.conf"

	[ -f "${CURRENT}/etc/php-fpm.conf.default" ] && "${CP:-cp}" "${CURRENT}/etc/php-fpm.conf.default" "$FPM_CONF"
	[ -f "${CURRENT}/etc/php-fpm.d/www.conf.default" ] && "${CP:-cp}" "${CURRENT}/etc/php-fpm.d/www.conf.default" "$POOL_CONF"

	"${SED:-sed}" -i 's|^;\?pid *=.*|pid = /run/php/php-fpm.pid|' "$FPM_CONF"
	"${SED:-sed}" -i 's|^listen *=.*|listen = /run/php/php-fpm.sock|' "$POOL_CONF"
	"${SED:-sed}" -i 's|^;\?listen.owner *=.*|listen.owner = www-data|' "$POOL_CONF"
	"${SED:-sed}" -i 's|^;\?listen.group *=.*|listen.group = www-data|' "$POOL_CONF"
	"${SED:-sed}" -i 's|^;\?listen.mode *=.*|listen.mode = 0660|' "$POOL_CONF"
}

# ==================================================
# Service registration
# ==================================================

driver_register_services() {
	[ "${CLIENT_ONLY:-0}" -eq 0 ] || return 0

	log "Registering systemd service '${SERVICE_NAME}'"
	DOC_URL=$("${PRINTF:-printf}" "%s://%s/docs.php" "$PHP_SCHEME" "$PHP_HOST")

	"${CAT:-cat}" <<EOF > "/etc/systemd/system/${SERVICE_NAME}.service"
[Unit]
Description=PHP ${RESOLVED_PHP_FULL} FastCGI Process Manager (Source Build)
Documentation=${DOC_URL}
After=network.target

[Service]
Type=notify
RuntimeDirectory=php
RuntimeDirectoryMode=0755
ExecStart=/usr/sbin/php-fpm --nodaemonize --fpm-config ${CURRENT}/etc/php-fpm.conf
ExecReload=/bin/kill -USR2 \$MAINPID
Restart=on-failure
RestartSec=5

[Install]
WantedBy=multi-user.target
EOF

	"${CHMOD:-chmod}" 644 "/etc/systemd/system/${SERVICE_NAME}.service"
}
