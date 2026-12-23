#!/bin/sh
#: Name:        source.sh
#: Purpose:     Modular Lighttpd source compilation driver
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.0
#: Requires:    build-essential wget ca-certificates libssl-dev libpcre2-dev zlib1g-dev libbrotli-dev pkg-config
set -eu

if [ -r /home/homedir.dat ]; then
        HOME="$("${CAT:-cat}" /home/homedir.dat)"
        [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

MAKE="${MAKE:-$(command -v make 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/make')}"
CC="${CC:-$(command -v gcc 2>/dev/null || command -v cc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/gcc')}"
NPROC="${NPROC:-$(command -v nproc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/nproc')}"
PIGZ="${PIGZ:-$(command -v pigz 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/pigz')}"

BASE="/opt/lighttpd"
RELEASES="${BASE}/releases"
CURRENT="${BASE}/current"
DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/lighttpd/drivers}"
LIGHTTPD_MANIFEST_FILE="${LIGHTTPD_MANIFEST_FILE:-${DRIVER_DIR}/lighttpd_configure.manifest}"

LIGHTTPD_SCHEME="https"
ARCHIVE_HOST="$("${PRINTF:-printf}" "%s.%s.%s" "download" "lighttpd" "net")"

driver_check_dependencies() {
        [ -n "${LIGHTTPD_VERSION:-}" ] || die "--version is required for --driver source (e.g. 1.4.77)"
        for CMD in "${WGET:-wget}" "${TAR:-tar}" "${SHA256SUM:-sha256sum}" "${MAKE}" "${CC}" "${NPROC}" "${GZIP:-gzip}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
        do
                command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
        done
        MAJOR_MINOR="$("${PRINTF:-printf}" '%s' "${LIGHTTPD_VERSION}" | "${CUT:-cut}" -d. -f1,2)"
        RELEASE_NAME="lighttpd-${LIGHTTPD_VERSION}"
        RELEASE_DIR="${RELEASES}/${RELEASE_NAME}"
        ARCHIVE="${RELEASE_NAME}.tar.gz"
        URL="$("${PRINTF:-printf}" "%s://%s/lighttpd/releases-%s.x" "${LIGHTTPD_SCHEME}" "${ARCHIVE_HOST}" "${MAJOR_MINOR}")"
        BUILD_JOBS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"
}

driver_check_existing() {
        [ -e "${CURRENT}" ] || [ -L "${CURRENT}" ] && die "Existing installation: ${CURRENT}"
        [ -d "${RELEASE_DIR}" ] && die "Existing release directory: ${RELEASE_DIR}"
        [ -e "${UNIT}" ] && die "Existing service: ${UNIT}"
        return 0
}

driver_acquire_software() {
        WORK_DIR="${TMP:-/tmp}"
        if [ -n "${LOCAL_TARBALL_PATH:-}" ]; then
                [ -f "${LOCAL_TARBALL_PATH}" ] || die "Tarball not found: ${LOCAL_TARBALL_PATH}"
                "${CP:-cp}" "${LOCAL_TARBALL_PATH}" "${WORK_DIR}/${ARCHIVE}"
                return 0
        fi

        log "Downloading ${ARCHIVE} and SHA-256 checksum from ${ARCHIVE_HOST}"
        "${WGET:-wget}" --spider -q "${URL}/${ARCHIVE}" || die "Archive not found: ${URL}/${ARCHIVE}"
        "${WGET:-wget}" -q -O "${WORK_DIR}/${ARCHIVE}" "${URL}/${ARCHIVE}" || die "Download failed: ${ARCHIVE}"
        "${WGET:-wget}" -q -O "${WORK_DIR}/sha256sum.txt" "${URL}/sha256sum.txt" || die "SHA-256 download failed"

        EXPECTED_SHA="$("${AWK:-awk}" -v f="${ARCHIVE}" '$2 ~ f {print $1; exit}' "${WORK_DIR}/sha256sum.txt")"
        [ -n "${EXPECTED_SHA}" ] || die "SHA-256 checksum not found for ${ARCHIVE}"
        "${PRINTF:-printf}" '%s  %s\n' "${EXPECTED_SHA}" "${WORK_DIR}/${ARCHIVE}" | "${SHA256SUM:-sha256sum}" -c - || die "SHA-256 verification failed"
}
driver_install_software() {
        WORK_DIR="${TMP:-/tmp}"
        SRC_DIR="${WORK_DIR}/${RELEASE_NAME}"
        BUILD_LOG="${WORK_DIR}/lighttpd-build.log"

        DECOMPRESS_BIN="${GZIP:-gzip}"
        command -v "${PIGZ}" >/dev/null 2>&1 && DECOMPRESS_BIN="${PIGZ}"

        log "Extracting ${ARCHIVE}"
        "${DECOMPRESS_BIN}" -dc "${WORK_DIR}/${ARCHIVE}" | "${TAR:-tar}" -xf - -C "${WORK_DIR}" || die "Extract failed"
        [ -d "${SRC_DIR}" ] || die "Source directory missing: ${SRC_DIR}"

        "${MKDIR:-mkdir}" -p "${RELEASES}"

        log "Configuring and compiling Lighttpd ${LIGHTTPD_VERSION} (jobs: ${BUILD_JOBS})"
        if ! (
                cd "${SRC_DIR}" || exit 1
                set -- \
                        "--prefix=${RELEASE_DIR}" \
                        "--sysconfdir=${CONFIGDIR}" \
                        "--libdir=${RELEASE_DIR}/lib" \
                        "--with-openssl" \
                        "--with-pcre2" \
                        "--with-zlib" \
                        "--with-brotli"

                if [ -r "${LIGHTTPD_MANIFEST_FILE}" ]; then
                        CLEAN_MANIFEST="${WORK_DIR}/manifest.clean"
                        "${TR:-tr}" -d '\r' < "${LIGHTTPD_MANIFEST_FILE}" \
                                | "${SED:-sed}" -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
                                | "${GREP:-grep}" -v '^$' > "${CLEAN_MANIFEST}"
                        while IFS= read -r LINE; do set -- "$@" "${LINE}"; done < "${CLEAN_MANIFEST}"
                fi

                if [ -n "${LIGHTTPD_CONFIGURE_OPTS:-}" ]; then
                        # shellcheck disable=SC2086
                        set -- "$@" ${LIGHTTPD_CONFIGURE_OPTS}
                fi

                ./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
                "${MAKE}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
                "${MAKE}" install >>"${BUILD_LOG}" 2>&1 || exit 1
        ); then
                "${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
                die "Lighttpd source compilation failed"
        fi

        "${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
        "${CHMOD:-chmod}" -R 755 "${BASE}" "${RELEASES}" "${RELEASE_DIR}"
        "${LN:-ln}" -sfn "${RELEASE_DIR}" "${CURRENT}"
        "${LN:-ln}" -sf "${CURRENT}/sbin/lighttpd" /usr/sbin/lighttpd

        # Prepend server.modules-dir so source builds find their .so modules cleanly
        TMP_CONF="${WORK_DIR}/lighttpd.conf.new"
        "${PRINTF:-printf}" 'server.modules-dir = "%s/lib"\n' "${CURRENT}" > "${TMP_CONF}"
        "${CAT:-cat}" "${CONFIG_FILE}" >> "${TMP_CONF}"
        "${MV:-mv}" "${TMP_CONF}" "${CONFIG_FILE}"
}

driver_configure_backend() { :; }

driver_register_services() {
        "${CAT:-cat}" > "${UNIT}" <<'EOF'
[Unit]
Description=Lighttpd Daemon (Source Build)
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=simple
PIDFile=/run/lighttpd.pid
ExecStartPre=/usr/sbin/lighttpd -tt -f /etc/lighttpd/lighttpd.conf
ExecStart=/usr/sbin/lighttpd -D -f /etc/lighttpd/lighttpd.conf
ExecReload=/bin/kill -USR1 $MAINPID
Restart=on-failure
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
        "${CHMOD:-chmod}" 644 "${UNIT}"
}
