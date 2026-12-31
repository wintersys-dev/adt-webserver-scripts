#!/bin/sh
#: Name:        source.sh
#: Purpose:     Source compilation driver for NGINX & freenginx (with PGP verification)
#: Author:      Peter Winter
#: Date:        31/12/2026
#: Version:     1.2
#: Requires:    build-essential wget ca-certificates gnupg libpcre2-dev zlib1g-dev libssl-dev

NGINX_FLAVOR="${NGINX_FLAVOR:-nginx}"
NGINX_MANIFEST_FILE="${NGINX_MODULES_MANIFEST:-${NGINX_MANIFEST_FILE:-${SCRIPT_DIR}/manifests/modules.manifest}}"
NGINX_RELEASES_DIR="/opt/nginx/releases"
NGINX_CURRENT_LINK="/opt/nginx/current"

driver_check_dependencies() {
	[ -n "${NGINX_VERSION}" ] || die "--version is required for --driver source (e.g. 1.28.0)"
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
	SRC_DIR="${TMP}/${NGINX_FLAVOR}-${NGINX_VERSION}"
	[ -d "${SRC_DIR}" ] || die "Extracted source directory not found: ${SRC_DIR}"

	RELEASE_DIR="${NGINX_RELEASES_DIR}/${NGINX_FLAVOR}-${NGINX_VERSION}"
	BUILD_LOG="${TMP}/nginx-build.log"
	"${MKDIR:-mkdir}" -p "${RELEASE_DIR}" /etc/nginx /var/log/nginx /var/cache/nginx/client_temp /var/cache/nginx/proxy_temp /var/cache/nginx/fastcgi_temp /var/cache/nginx/uwsgi_temp /var/cache/nginx/scgi_temp

	BUILD_JOBS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"

	log "Configuring and compiling ${NGINX_FLAVOR} ${NGINX_VERSION} using ${NGINX_MANIFEST_FILE} (jobs: ${BUILD_JOBS})"
	if ! (
		cd "${SRC_DIR}" || exit 1
		set -- \
			--prefix="${RELEASE_DIR}" \
			--sbin-path="${RELEASE_DIR}/sbin/nginx" \
			--modules-path="${RELEASE_DIR}/modules" \
			--conf-path=/etc/nginx/nginx.conf \
			--error-log-path=/var/log/nginx/error.log \
			--http-log-path=/var/log/nginx/access.log \
			--pid-path=/run/nginx.pid \
			--lock-path=/run/nginx.lock \
			--http-client-body-temp-path=/var/cache/nginx/client_temp \
			--http-proxy-temp-path=/var/cache/nginx/proxy_temp \
			--http-fastcgi-temp-path=/var/cache/nginx/fastcgi_temp \
			--http-uwsgi-temp-path=/var/cache/nginx/uwsgi_temp \
			--http-scgi-temp-path=/var/cache/nginx/scgi_temp \
			--user="${NGINX_USER}" \
			--group="${NGINX_USER}"

		while IFS= read -r LINE || [ -n "${LINE}" ]
		do
			LINE="$("${PRINTF:-printf}" '%s' "${LINE}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
			[ -n "${LINE}" ] || continue
			eval "set -- \"\$@\" ${LINE}"
		done < "${NGINX_MANIFEST_FILE}"

		./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" install >>"${BUILD_LOG}" 2>&1 || exit 1
	)
	then
		"${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
		die "${NGINX_FLAVOR} source compilation failed"
	fi

	"${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
	"${LN:-ln}" -sfn "${RELEASE_DIR}" "${NGINX_CURRENT_LINK}"
	"${LN:-ln}" -sfn "${NGINX_CURRENT_LINK}/sbin/nginx" "${NGINX_BIN}"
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

