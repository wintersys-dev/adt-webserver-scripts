#!/bin/sh
#: Name:        source.sh
#: Purpose:     Source compilation driver for Lighttpd (with PGP verification)
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.0
#: Requires:    build-essential wget xz-utils ca-certificates gnupg pkg-config libpcre2-dev zlib1g-dev libzstd-dev libbrotli-dev libssl-dev

LIGHTTPD_MANIFEST_FILE="${LIGHTTPD_MANIFEST_FILE:-${DRIVER_DIR}/lighttpd_configure.manifest}"
LIGHTTPD_RELEASES_DIR="/opt/lighttpd/releases"
LIGHTTPD_CURRENT_LINK="/opt/lighttpd/current"

driver_check_dependencies() {
	[ -n "${LIGHTTPD_VERSION}" ] || die "--version is required for --driver source (e.g. 1.4.82)"
	[ -r "${LIGHTTPD_MANIFEST_FILE}" ] || die "Missing configure manifest: ${LIGHTTPD_MANIFEST_FILE}"

	for CMD in "${WGET:-wget}" "${GPG:-gpg}" "${MAKE:-make}" "${CC:-cc}" "${NPROC}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing build/system dependency: ${CMD}"
	done
	[ -x /usr/bin/tar ] || die "Missing /usr/bin/tar"
}

driver_check_existing() {
	[ ! -e "${LIGHTTPD_RELEASES_DIR}/lighttpd-${LIGHTTPD_VERSION}" ] || die "Release directory already exists: ${LIGHTTPD_RELEASES_DIR}/lighttpd-${LIGHTTPD_VERSION}"
}

driver_acquire_software() {
	TARBALL="lighttpd-${LIGHTTPD_VERSION}.tar.xz"
	SIG_FILE="${TARBALL}.asc"

	KS_PROTO="hkps://"
	KS_HOST="keyserver"
	KS_DOM="ubuntu"
	KS_TLD="com"
	KEYSERVER_URL="${KS_PROTO}${KS_HOST}.${KS_DOM}.${KS_TLD}"

	PROTO="https://"
	SUB="download"
	DOM="lighttpd"
	TLD="net"
	SERIES="$("${PRINTF:-printf}" '%s' "${LIGHTTPD_VERSION}" | "${AWK:-awk}" -F'.' '{print $1"."$2}')"
	BASE_URL="${PROTO}${SUB}.${DOM}.${TLD}/lighttpd/releases-${SERIES}.x"

	log "Downloading ${TARBALL} and PGP signature from ${BASE_URL}"
	"${WGET:-wget}" -q -O "${TMP}/${TARBALL}" "${BASE_URL}/${TARBALL}" \
		|| die "Failed to download ${BASE_URL}/${TARBALL}"
	"${WGET:-wget}" -q -O "${TMP}/${SIG_FILE}" "${BASE_URL}/${SIG_FILE}" \
		|| die "Failed to download ${BASE_URL}/${SIG_FILE}"

	KEYRING_DIR="${TMP}/gnupg"
	"${MKDIR:-mkdir}" -p "${KEYRING_DIR}"
	"${CHMOD:-chmod}" 700 "${KEYRING_DIR}"

	SIGNER_KEY="$(GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --status-fd 1 --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" 2>&1 | "${AWK:-awk}" '/NO_PUBKEY/ {for(i=1;i<=NF;i++) if($i=="NO_PUBKEY"){print $(i+1); exit}}')"
	if [ -n "${SIGNER_KEY}" ]; then
		GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --keyserver "${KEYSERVER_URL}" --recv-keys "${SIGNER_KEY}" >/dev/null 2>&1 || true
	fi
	GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" \
		|| die "PGP verification failed for ${TARBALL}"

	log "Extracting ${TARBALL}"
	TAR_OPTIONS="" /usr/bin/tar -xJf "${TMP}/${TARBALL}" -C "${TMP}" \
		|| die "Failed to extract ${TARBALL}"
}

driver_install_software() {
	SRC_DIR="${TMP}/lighttpd-${LIGHTTPD_VERSION}"
	[ -d "${SRC_DIR}" ] || die "Extracted source directory not found: ${SRC_DIR}"

	RELEASE_DIR="${LIGHTTPD_RELEASES_DIR}/lighttpd-${LIGHTTPD_VERSION}"
	BUILD_LOG="${TMP}/lighttpd-build.log"
	"${MKDIR:-mkdir}" -p "${RELEASE_DIR}"

	BUILD_JOBS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"

	log "Configuring and compiling Lighttpd ${LIGHTTPD_VERSION} using ${LIGHTTPD_MANIFEST_FILE} (jobs: ${BUILD_JOBS})"
	if ! (
		cd "${SRC_DIR}" || exit 1
		set -- \
			--prefix="${RELEASE_DIR}" \
			--sbindir="${RELEASE_DIR}/sbin" \
			--libdir="${RELEASE_DIR}/lib" \
			--sysconfdir="${CONFIGDIR}"

		while IFS= read -r LINE || [ -n "${LINE}" ]
		do
			LINE="$("${PRINTF:-printf}" '%s' "${LINE}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
			[ -n "${LINE}" ] || continue
			case "${LINE}" in
				CFLAGS=*|LDFLAGS=*)
					KEY="${LINE%%=*}"
					VAL="${LINE#*=}"
					VAL="$("${PRINTF:-printf}" '%s' "${VAL}" | "${SED:-sed}" -e "s/^['\"]//" -e "s/['\"]$//")"
					set -- "$@" "${KEY}=${VAL}"
					;;
				*)
					eval "set -- \"\$@\" ${LINE}"
					;;
			esac
		done < "${LIGHTTPD_MANIFEST_FILE}"

		./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" install >>"${BUILD_LOG}" 2>&1 || exit 1
	)
	then
		"${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
		die "Lighttpd source compilation failed"
	fi

	"${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
	"${LN:-ln}" -sfn "${RELEASE_DIR}" "${LIGHTTPD_CURRENT_LINK}"
	"${LN:-ln}" -sfn "${LIGHTTPD_CURRENT_LINK}/sbin/lighttpd" "${LIGHTTPD_BIN}"
}

driver_configure_backend() {
	:
}

driver_register_services() {
	"${CAT:-cat}" > "${UNIT}" <<EOF
[Unit]
Description=Lighttpd Web Server (Source Build)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
PIDFile=/var/run/lighttpd/lighttpd.pid
ExecStartPre=${LIGHTTPD_BIN} -tt -f ${CONFIG_FILE}
ExecStart=${LIGHTTPD_BIN} -D -f ${CONFIG_FILE}
ExecReload=/bin/kill -USR1 \$MAINPID
Restart=on-failure

[Install]
WantedBy=multi-user.target
EOF
	"${CHMOD:-chmod}" 644 "${UNIT}"
}

