#!/bin/sh
#: Name:        source.sh
#: Purpose:     Modular Apache HTTP Server source compilation driver
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.0
#: Requires:    build-essential wget ca-certificates libssl-dev libpcre2-dev libapr1-dev libaprutil1-dev zlib1g-dev libnghttp2-dev libbrotli-dev
set -eu

if [ -r /home/homedir.dat ]; then
        HOME="$("${CAT:-cat}" /home/homedir.dat)"
        [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

MAKE="${MAKE:-$(command -v make 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/make')}"
CC="${CC:-$(command -v gcc 2>/dev/null || command -v cc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/gcc')}"
NPROC="${NPROC:-$(command -v nproc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/nproc')}"
PIGZ="${PIGZ:-$(command -v pigz 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/pigz')}"

BASE="/opt/apache"
RELEASES="${BASE}/releases"
CURRENT="${BASE}/current"
DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/apache/drivers}"
APACHE_MANIFEST_FILE="${APACHE_MANIFEST_FILE:-${DRIVER_DIR}/apache_configure.manifest}"

APACHE_SCHEME="https"
ARCHIVE_HOST="$("${PRINTF:-printf}" "%s.%s.%s" "downloads" "apache" "org")"

driver_check_dependencies() {
        [ -n "${APACHE_VERSION:-}" ] || die "--version is required for --driver source (e.g. 2.4.63)"
        for CMD in "${WGET:-wget}" "${TAR:-tar}" "${SHA256SUM:-sha256sum}" "${MAKE}" "${CC}" "${NPROC}" "${GZIP:-gzip}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
        do
                command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
        done
        RELEASE_NAME="httpd-${APACHE_VERSION}"
        RELEASE_DIR="${RELEASES}/${RELEASE_NAME}"
        ARCHIVE="${RELEASE_NAME}.tar.gz"
        URL="$("${PRINTF:-printf}" "%s://%s/httpd" "${APACHE_SCHEME}" "${ARCHIVE_HOST}")"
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
        "${WGET:-wget}" -q -O "${WORK_DIR}/${ARCHIVE}.sha256" "${URL}/${ARCHIVE}.sha256" || die "SHA-256 download failed"

        EXPECTED_SHA="$("${AWK:-awk}" '{print $1; exit}' "${WORK_DIR}/${ARCHIVE}.sha256")"
        [ -n "${EXPECTED_SHA}" ] || die "Empty SHA-256 checksum"
        "${PRINTF:-printf}" '%s  %s\n' "${EXPECTED_SHA}" "${WORK_DIR}/${ARCHIVE}" | "${SHA256SUM:-sha256sum}" -c - || die "SHA-256 verification failed"
}
driver_install_software() {
        WORK_DIR="${TMP:-/tmp}"
        SRC_DIR="${WORK_DIR}/${RELEASE_NAME}"
        BUILD_LOG="${WORK_DIR}/apache-build.log"

        DECOMPRESS_BIN="${GZIP:-gzip}"
        command -v "${PIGZ}" >/dev/null 2>&1 && DECOMPRESS_BIN="${PIGZ}"

        log "Extracting ${ARCHIVE}"
        "${DECOMPRESS_BIN}" -dc "${WORK_DIR}/${ARCHIVE}" | "${TAR:-tar}" -xf - -C "${WORK_DIR}" || die "Extract failed"
        [ -d "${SRC_DIR}" ] || die "Source directory missing: ${SRC_DIR}"

        "${MKDIR:-mkdir}" -p "${RELEASES}" /run/apache2

        log "Configuring and compiling Apache ${APACHE_VERSION} (jobs: ${BUILD_JOBS})"
        if ! (
                cd "${SRC_DIR}" || exit 1
                set -- \
                        "--prefix=${RELEASE_DIR}" \
                        "--sysconfdir=${CONFIGDIR}" \
                        "--logfiledir=${LOGDIR}" \
                        "--runtimedir=/run/apache2" \
                        "--with-mpm=event" \
                        "--enable-mpms-shared=all" \
                        "--enable-mods-shared=most" \
                        "--enable-ssl" \
                        "--enable-http2" \
                        "--enable-proxy" \
                        "--enable-proxy-fcgi" \
                        "--enable-rewrite" \
                        "--enable-headers" \
                        "--enable-expires" \
                        "--enable-deflate" \
                        "--enable-brotli" \
                        "--enable-so"

                if [ -r "${APACHE_MANIFEST_FILE}" ]; then
                        CLEAN_MANIFEST="${WORK_DIR}/manifest.clean"
                        "${TR:-tr}" -d '\r' < "${APACHE_MANIFEST_FILE}" \
                                | "${SED:-sed}" -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
                                | "${GREP:-grep}" -v '^$' > "${CLEAN_MANIFEST}"
                        while IFS= read -r LINE; do set -- "$@" "${LINE}"; done < "${CLEAN_MANIFEST}"
                fi

                if [ -n "${APACHE_CONFIGURE_OPTS:-}" ]; then
                        # shellcheck disable=SC2086
                        set -- "$@" ${APACHE_CONFIGURE_OPTS}
                fi

                ./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
                "${MAKE}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
                "${MAKE}" install >>"${BUILD_LOG}" 2>&1 || exit 1
        ); then
                "${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
                die "Apache source compilation failed"
        fi

        "${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
        "${CHMOD:-chmod}" -R 755 "${BASE}" "${RELEASES}" "${RELEASE_DIR}"
        "${LN:-ln}" -sfn "${RELEASE_DIR}" "${CURRENT}"
        "${LN:-ln}" -sf "${CURRENT}/bin/httpd" /usr/sbin/apache2
        "${LN:-ln}" -sf "${CURRENT}/bin/apachectl" /usr/sbin/apache2ctl

        "${CAT:-cat}" > "${CONFIGDIR}/httpd.conf" <<EOF
ServerRoot "${CURRENT}"
PidFile /run/apache2/apache2.pid
User ${APACHE_USER}
Group ${APACHE_USER}

LoadModule mpm_event_module modules/mod_mpm_event.so
LoadModule authn_core_module modules/mod_authn_core.so
LoadModule authz_core_module modules/mod_authz_core.so
LoadModule authz_host_module modules/mod_authz_host.so
LoadModule dir_module modules/mod_dir.so
LoadModule mime_module modules/mod_mime.so
LoadModule log_config_module modules/mod_log_config.so
LoadModule env_module modules/mod_env.so
LoadModule setenvif_module modules/mod_setenvif.so
LoadModule headers_module modules/mod_headers.so
LoadModule rewrite_module modules/mod_rewrite.so
LoadModule ssl_module modules/mod_ssl.so
LoadModule http2_module modules/mod_http2.so
LoadModule proxy_module modules/mod_proxy.so
LoadModule proxy_fcgi_module modules/mod_proxy_fcgi.so
LoadModule deflate_module modules/mod_deflate.so
LoadModule brotli_module modules/mod_brotli.so
LoadModule expires_module modules/mod_expires.so
LoadModule unixd_module modules/mod_unixd.so

TypesConfig ${CONFIGDIR}/mime.types
DirectoryIndex index.php index.html

Include ${CONFIGDIR}/ports.conf
IncludeOptional ${CONFIGDIR}/conf-enabled/*.conf
IncludeOptional ${CONFIGDIR}/sites-enabled/*.conf
EOF
}

driver_configure_backend() { :; }

driver_register_services() {
        "${CAT:-cat}" > "${UNIT}" <<'EOF'
[Unit]
Description=Apache HTTP Server (Source Build)
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=forking
RuntimeDirectory=apache2
PIDFile=/run/apache2/apache2.pid
ExecStartPre=/usr/sbin/apache2ctl -t
ExecStart=/usr/sbin/apache2ctl -k start
ExecReload=/usr/sbin/apache2ctl -k graceful
ExecStop=/usr/sbin/apache2ctl -k graceful-stop
PrivateTmp=true
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
        "${CHMOD:-chmod}" 644 "${UNIT}"
}
