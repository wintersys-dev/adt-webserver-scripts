#!/bin/sh
#: Name:        source.sh
#: Purpose:     Source compilation driver for PHP (with SHA-256 verification, php_configure.manifest & PECL support)
#: Author:      Peter Winter
#: Date:        26/12/2026
#: Version:     1.2
#: Requires:    build-essential wget ca-certificates pkg-config autoconf bison re2c libxml2-dev libssl-dev libsqlite3-dev libcurl4-openssl-dev libjpeg-dev libwebp-dev libfreetype6-dev libicu-dev libonig-dev libzip-dev libsodium-dev libreadline-dev libpq-dev libsystemd-dev

PHP_MANIFEST_BUILD="${PHP_MANIFEST_BUILD:-${DRIVER_DIR}/php_configure.manifest}"
PHP_RELEASES_DIR="/opt/php/releases"
PHP_CURRENT_LINK="/opt/php/current"

driver_check_dependencies() {
	[ -n "${PHP_VERSION}" ] || die "--version is required for --driver source (e.g. 8.4.29)"
	case "${PHP_VERSION}" in *.*.*) ;; *) die "Full X.Y.Z version required for --driver source (got: ${PHP_VERSION})" ;; esac
	[ -r "${PHP_MANIFEST_BUILD}" ] || die "Missing configure manifest: ${PHP_MANIFEST_BUILD}"

	for CMD in "${WGET:-wget}" sha256sum "${MAKE:-make}" "${CC:-cc}" "${NPROC}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${WC:-wc}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing build/system dependency: ${CMD}"
	done
	[ -x /usr/bin/tar ] || die "Missing /usr/bin/tar"
}

driver_check_existing() {
	[ ! -e "${PHP_RELEASES_DIR}/php-${PHP_VERSION}" ] || die "Release directory already exists: ${PHP_RELEASES_DIR}/php-${PHP_VERSION}"
}

driver_acquire_software() {
	TARBALL="php-${PHP_VERSION}.tar.xz"

	PROTO="https://"
	SUB="www"
	DOM="php"
	TLD="net"
	BASE_URL="${PROTO}${SUB}.${DOM}.${TLD}"

	log "Downloading ${TARBALL} and SHA-256 checksum from ${BASE_URL}"
	"${WGET:-wget}" -q -O "${TMP}/${TARBALL}" "${BASE_URL}/distributions/${TARBALL}" \
		|| die "Failed to download ${BASE_URL}/distributions/${TARBALL}"

	EXPECTED_SHA="$("${WGET:-wget}" -q -O - "${BASE_URL}/releases/index.php?json&version=${PHP_VERSION}" \
		| "${AWK:-awk}" -v t="${TARBALL}" '
			index($0, t) { found=1 }
			found && /"sha256"/ {
				gsub(/.*"sha256"[[:space:]]*:[[:space:]]*"/, "")
				gsub(/".*/, "")
				print; exit
			}
		')"
	[ -n "${EXPECTED_SHA}" ] || die "Unable to retrieve official SHA-256 checksum for ${TARBALL}"

	ACTUAL_SHA="$(sha256sum "${TMP}/${TARBALL}" | "${AWK:-awk}" '{print $1}')"
	[ "${ACTUAL_SHA}" = "${EXPECTED_SHA}" ] || die "SHA-256 checksum mismatch for ${TARBALL} (expected ${EXPECTED_SHA}, got ${ACTUAL_SHA})"

	log "Extracting ${TARBALL}"
	TAR_OPTIONS="" /usr/bin/tar -xJf "${TMP}/${TARBALL}" -C "${TMP}" \
		|| die "Failed to extract ${TARBALL}"
}

install_pecl_extensions() {
	[ -n "${EXTENSIONS}" ] || return 0
	PECL_BIN="${RELEASE_DIR}/bin/pecl"
	[ -x "${PECL_BIN}" ] || return 0

	"${PECL_BIN}" channel-update pecl.php.net >/dev/null 2>&1 || true

	OLD_IFS="${IFS}"
	IFS=','
	for EXT in ${EXTENSIONS}; do
		EXT="$("${PRINTF:-printf}" '%s' "${EXT}" | "${SED:-sed}" 's/^[[:space:]]*//;s/[[:space:]]*$//')"
		[ -n "${EXT}" ] || continue
		case "${EXT}" in
			apcu|redis|igbinary|memcached|msgpack|yaml)
				log "Building PECL extension: ${EXT}"
				"${PRINTF:-printf}" '\n' | "${PECL_BIN}" install -f "${EXT}" >>"${BUILD_LOG}" 2>&1 \
					|| { "${TAIL:-tail}" -n 30 "${BUILD_LOG}" >&2; die "PECL install failed for ${EXT}"; }
				for SAPI in cli fpm; do
					"${PRINTF:-printf}" 'extension=%s.so\n' "${EXT}" > "${CONFIG_BASE}/${SAPI}/conf.d/20-${EXT}.ini"
					"${CHMOD:-chmod}" 644 "${CONFIG_BASE}/${SAPI}/conf.d/20-${EXT}.ini"
				done
				;;
		esac
	done
	IFS="${OLD_IFS}"
}

driver_install_software() {
	SRC_DIR="${TMP}/php-${PHP_VERSION}"
	[ -d "${SRC_DIR}" ] || die "Extracted source directory not found: ${SRC_DIR}"

	RELEASE_DIR="${PHP_RELEASES_DIR}/php-${PHP_VERSION}"
	CONFIG_BASE="/etc/php/${MAJOR_MINOR}"
	BUILD_LOG="${TMP}/php-build.log"
	"${MKDIR:-mkdir}" -p "${RELEASE_DIR}" "${CONFIG_BASE}/cli/conf.d" "${CONFIG_BASE}/fpm/pool.d" "${CONFIG_BASE}/fpm/conf.d"

	BUILD_JOBS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"

	log "Configuring and compiling PHP ${PHP_VERSION} using ${PHP_MANIFEST_BUILD} (jobs: ${BUILD_JOBS})"
	if ! (
		cd "${SRC_DIR}" || exit 1
		set -- \
			--prefix="${RELEASE_DIR}" \
			--sysconfdir="${CONFIG_BASE}" \
			--with-config-file-path="${CONFIG_BASE}/cli" \
			--with-config-file-scan-dir="${CONFIG_BASE}/cli/conf.d"

		while IFS= read -r LINE || [ -n "${LINE}" ]
		do
			LINE="$("${PRINTF:-printf}" '%s' "${LINE}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
			[ -n "${LINE}" ] || continue
			[ "${CLI_ONLY}" -eq 1 ] && case "${LINE}" in *fpm*) continue ;; esac
			eval "set -- \"\$@\" ${LINE}"
		done < "${PHP_MANIFEST_BUILD}"

		(
			while :; do
				sleep 30
				[ -f "${BUILD_LOG}" ] && "${PRINTF:-printf}" "  ... still compiling PHP %s (%s log lines)\n" "${PHP_VERSION}" "$("${WC:-wc}" -l < "${BUILD_LOG}")"
			done
		) &
		HEARTBEAT_PID=$!
		trap 'kill "${HEARTBEAT_PID}" 2>/dev/null || true' EXIT

		./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" install >>"${BUILD_LOG}" 2>&1 || exit 1
	)
	then
		"${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
		die "PHP source compilation failed"
	fi

	install_pecl_extensions

	"${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
	"${LN:-ln}" -sfn "${RELEASE_DIR}" "${PHP_CURRENT_LINK}"
	"${LN:-ln}" -sfn "${PHP_CURRENT_LINK}/bin/php" "${PHP_BIN}"

	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${LN:-ln}" -sfn "${PHP_CURRENT_LINK}/sbin/php-fpm" "/usr/sbin/${PHP_PREFIX}-fpm"
		"${LN:-ln}" -sfn "${PHP_CURRENT_LINK}/sbin/php-fpm" /usr/sbin/php-fpm
		[ -f "${CONFIG_BASE}/php-fpm.conf" ] || "${CP:-cp}" "${CONFIG_BASE}/php-fpm.conf.default" "${CONFIG_BASE}/php-fpm.conf"
		"${SED:-sed}" -i "s|^[;[:space:]]*include[[:space:]]*=.*|include=${CONFIG_BASE}/fpm/pool.d/*.conf|" "${CONFIG_BASE}/php-fpm.conf"
		[ -f "${CONFIG_BASE}/fpm/pool.d/www.conf" ] || "${CP:-cp}" "${CONFIG_BASE}/php-fpm.d/www.conf.default" "${CONFIG_BASE}/fpm/pool.d/www.conf"
	fi
}

driver_register_services() {
	[ "${CLI_ONLY}" -eq 0 ] || return 0
	"${CAT:-cat}" > "${UNIT}" <<EOF
[Unit]
Description=The PHP ${MAJOR_MINOR} FastCGI Process Manager (Source Build)
After=network.target

[Service]
Type=notify
RuntimeDirectory=php
RuntimeDirectoryMode=0755
PIDFile=/run/php/php-fpm.pid
ExecStart=/usr/sbin/php-fpm --nodaemonize --fpm-config /etc/php/${MAJOR_MINOR}/php-fpm.conf
ExecReload=/bin/kill -USR2 \$MAINPID

[Install]
WantedBy=multi-user.target
EOF
	"${CHMOD:-chmod}" 644 "${UNIT}"
	"${LN:-ln}" -sf "${UNIT}" "/etc/systemd/system/${PHP_PREFIX}-fpm.service"
}




