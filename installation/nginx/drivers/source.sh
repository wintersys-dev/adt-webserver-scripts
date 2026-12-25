#!/bin/sh
#: Name:        source.sh
#: Purpose:     Source compilation driver for NGINX & freenginx (with PGP verification)
#: Author:      Peter Winter
#: Date:        24/12/2026
#: Version:     1.1
#: Requires:    build-essential wget ca-certificates gnupg libpcre2-dev zlib1g-dev libssl-dev

NGINX_MANIFEST_FILE="${NGINX_MANIFEST_FILE:-${DRIVER_DIR}/nginx_configure.manifest}"
NGINX_RELEASES_DIR="/opt/nginx/releases"
NGINX_CURRENT_LINK="/opt/nginx/current"

driver_check_dependencies() {
        [ -n "${NGINX_VERSION}" ] || die "--version is required for --driver source (e.g. 1.31.11)"
        [ -r "${NGINX_MANIFEST_FILE}" ] || die "Missing configure manifest: ${NGINX_MANIFEST_FILE}"

        for CMD in "${WGET:-wget}" "${GPG:-gpg}" "${MAKE:-make}" "${CC:-cc}" "${NPROC}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
        do
                command -v "${CMD}" >/dev/null 2>&1 || die "Missing build/system dependency: ${CMD}"
        done
        [ -x /usr/bin/tar ] || die "Missing /usr/bin/tar"
}

driver_check_existing() {
        [ ! -e "${NGINX_RELEASES_DIR}/${NGINX_FLAVOR}-${NGINX_VERSION}" ] || die "Release directory already exists: ${NGINX_RELEASES_DIR}/${NGINX_FLAVOR}-${NGINX_VERSION}"
}

driver_acquire_software() {
	TARBALL="${NGINX_FLAVOR}-${NGINX_VERSION}.tar.gz"
	SIG_FILE="${TARBALL}.asc"

	PROTO="https://"
	KEYSERVER_URL="hkps://https://ubuntu.com"

	if [ "${NGINX_FLAVOR}" = "freenginx" ]; then
		HOST="freenginx"
		TLD="org"
		BASE_URL="${PROTO}${HOST}.${TLD}/download"
		KEY_URLS="${PROTO}${HOST}.${TLD}/keys/mdounin.key"
	else
		HOST="nginx"
		TLD="org"
		BASE_URL="${PROTO}${HOST}.${TLD}/download"
		KEY_URLS="${PROTO}${HOST}.${TLD}/keys/nginx_signing.key ${PROTO}${HOST}.${TLD}/keys/arut.key ${PROTO}${HOST}.${TLD}/keys/pluknet.key"
	fi

	log "Downloading ${TARBALL} and PGP signature from ${BASE_URL}"
	"${WGET:-wget}" -q -O "${TMP}/${TARBALL}" "${BASE_URL}/${TARBALL}" \
		|| die "Failed to download ${BASE_URL}/${TARBALL}"
	"${WGET:-wget}" -q -O "${TMP}/${SIG_FILE}" "${BASE_URL}/${SIG_FILE}" \
		|| die "Failed to download ${BASE_URL}/${SIG_FILE}"

	KEYRING_DIR="${TMP}/gnupg"
	"${MKDIR:-mkdir}" -p "${KEYRING_DIR}"
	"${CHMOD:-chmod}" 700 "${KEYRING_DIR}"

	KEY_IDX=1
	for KURL in ${KEY_URLS}
	do
		KEY_FILE="${TMP}/signing-${KEY_IDX}.key"
		if "${WGET:-wget}" -q -O "${KEY_FILE}" "${KURL}"; then
			GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --import "${KEY_FILE}" >/dev/null 2>&1 || true
		fi
		KEY_IDX=$(( KEY_IDX + 1 ))
	done

	if ! GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" >/dev/null 2>&1; then
		SIGNER_KEY="$(GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --status-fd 1 --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" 2>&1 | "${AWK:-awk}" '/NO_PUBKEY/ {for(i=1;i<=NF;i++) if($i=="NO_PUBKEY"){print $(i+1); exit}}')"
		if [ -n "${SIGNER_KEY}" ]; then
			GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --keyserver "${KEYSERVER_URL}" --recv-keys "${SIGNER_KEY}" >/dev/null 2>&1 || true
		fi
		GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" \
			|| die "PGP verification failed"
	fi

	log "Extracting ${TARBALL}"
	TAR_OPTIONS="" /usr/bin/tar -xzf "${TMP}/${TARBALL}" -C "${TMP}" \
		|| die "Failed to extract ${TARBALL}"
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
		"${SED:-sed}" -i "s|^include=.*|include=${CONFIG_BASE}/fpm/pool.d/*.conf|" "${CONFIG_BASE}/php-fpm.conf"
		[ -f "${CONFIG_BASE}/fpm/pool.d/www.conf" ] || "${CP:-cp}" "${CONFIG_BASE}/php-fpm.d/www.conf.default" "${CONFIG_BASE}/fpm/pool.d/www.conf"
	fi
}

driver_configure_backend() {
        if [ ! -f "${CONFIGDIR}/mime.types" ] && [ -f "${NGINX_CURRENT_LINK}/conf/mime.types" ]; then
                "${CP:-cp}" "${NGINX_CURRENT_LINK}/conf/mime.types" "${CONFIGDIR}/mime.types"
        fi
}

driver_register_services() {
        "${CAT:-cat}" > "${UNIT}" <<EOF
[Unit]
Description=${NGINX_FLAVOR} HTTP and reverse proxy server (Source Build)
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=forking
PIDFile=/run/nginx.pid
ExecStartPre=${NGINX_BIN} -t
ExecStart=${NGINX_BIN}
ExecReload=/bin/kill -s HUP \$MAINPID
TimeoutStopSec=5
KillMode=mixed

[Install]
WantedBy=multi-user.target
EOF
        "${CHMOD:-chmod}" 644 "${UNIT}"
}
