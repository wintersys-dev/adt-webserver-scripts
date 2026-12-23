#!/bin/sh
#: Name:        source.sh
#: Purpose:     Modular NGINX & freenginx source compilation driver
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.2
#: Requires:    build-essential git cmake wget gnupg ca-certificates libssl-dev zlib1g-dev libpcre2-dev libbrotli-dev
set -eu

if [ -r /home/homedir.dat ]; then
        HOME="$("${CAT:-cat}" /home/homedir.dat)"
        [ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

MAKE="${MAKE:-$(command -v make 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/make')}"
CC="${CC:-$(command -v gcc 2>/dev/null || command -v cc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/gcc')}"
NPROC="${NPROC:-$(command -v nproc 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/nproc')}"
PIGZ="${PIGZ:-$(command -v pigz 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/pigz')}"
GPG="${GPG:-$(command -v gpg 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/gpg')}"
GIT="${GIT:-$(command -v git 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/git')}"

DRIVER_DIR="${DRIVER_DIR:-${HOME}/installation/nginx/drivers}"
NGINX_MANIFEST_FILE="${NGINX_MANIFEST_FILE:-${DRIVER_DIR}/nginx_configure.manifest}"

NGINX_SCHEME="https"
if [ "${NGINX_FLAVOR:-nginx}" = "freenginx" ]; then
        BASE="/opt/freenginx"
        SOURCE_HOST="$("${PRINTF:-printf}" "%s.%s" "freenginx" "org")"
        PGP_KEY_URL="$("${PRINTF:-printf}" "%s://%s/keys/mdounin.key" "${NGINX_SCHEME}" "${SOURCE_HOST}")"
        EXPECTED_PGP_FINGERPRINT="13C82A63B603576156E30A4EA0EA981B66B0D967"
else
        BASE="/opt/nginx"
        SOURCE_HOST="$("${PRINTF:-printf}" "%s.%s" "nginx" "org")"
        PGP_KEY_URL="$("${PRINTF:-printf}" "%s://%s/keys/nginx_signing.key" "${NGINX_SCHEME}" "${SOURCE_HOST}")"
        EXPECTED_PGP_FINGERPRINT="8540A6F18833A80E9C1653A42FD21310B49F6B46"
fi

RELEASES="${BASE}/releases"
CURRENT="${BASE}/current"

driver_check_dependencies() {
        [ -n "${NGINX_VERSION:-}" ] || die "--version is required for --driver source"
        for CMD in "${WGET:-wget}" "${TAR:-tar}" "${GPG}" "${GIT}" "${MAKE}" "${CC}" "${NPROC}" "${GZIP:-gzip}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
        do
                command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
        done
        RELEASE_NAME="${NGINX_FLAVOR}-${NGINX_VERSION}"
        RELEASE_DIR="${RELEASES}/${RELEASE_NAME}"
        ARCHIVE="${RELEASE_NAME}.tar.gz"
        URL="$("${PRINTF:-printf}" "%s://%s/download" "${NGINX_SCHEME}" "${SOURCE_HOST}")"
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

        log "Downloading ${ARCHIVE} and PGP signature from ${SOURCE_HOST}"
        "${WGET:-wget}" --spider -q "${URL}/${ARCHIVE}" || die "Archive not found: ${URL}/${ARCHIVE}"
        "${WGET:-wget}" -q -O "${WORK_DIR}/${ARCHIVE}" "${URL}/${ARCHIVE}" || die "Download failed: ${ARCHIVE}"
        "${WGET:-wget}" -q -O "${WORK_DIR}/${ARCHIVE}.asc" "${URL}/${ARCHIVE}.asc" || die "Signature download failed"
        "${WGET:-wget}" -q -O "${WORK_DIR}/signing.key" "${PGP_KEY_URL}" || die "PGP key download failed"

        GNUPGHOME="${WORK_DIR}/gnupg"
        export GNUPGHOME
        "${MKDIR:-mkdir}" -p "${GNUPGHOME}" && "${CHMOD:-chmod}" 700 "${GNUPGHOME}"
        "${GPG}" --batch --quiet --import "${WORK_DIR}/signing.key" || die "Failed to import PGP key"

        ACTUAL_FINGERPRINT="$("${GPG}" --batch --list-keys --with-colons | "${AWK:-awk}" -F: '$1 == "fpr" { print $10; exit }')"
        [ "${ACTUAL_FINGERPRINT}" = "${EXPECTED_PGP_FINGERPRINT}" ] || die "PGP fingerprint mismatch: ${ACTUAL_FINGERPRINT}"

        "${GPG}" --batch --quiet --verify "${WORK_DIR}/${ARCHIVE}.asc" "${WORK_DIR}/${ARCHIVE}" || die "PGP verification failed"
        unset GNUPGHOME
}
driver_install_software() {
        WORK_DIR="${TMP:-/tmp}"
        SRC_DIR="${WORK_DIR}/${RELEASE_NAME}"
        BUILD_LOG="${WORK_DIR}/nginx-build.log"
        MODULES_DIR="/usr/local/src/nginx-modules"

        DECOMPRESS_BIN="${GZIP:-gzip}"
        command -v "${PIGZ}" >/dev/null 2>&1 && DECOMPRESS_BIN="${PIGZ}"

        log "Extracting ${ARCHIVE}"
        "${DECOMPRESS_BIN}" -dc "${WORK_DIR}/${ARCHIVE}" | "${TAR:-tar}" -xf - -C "${WORK_DIR}" || die "Extract failed"
        [ -d "${SRC_DIR}" ] || die "Source directory missing: ${SRC_DIR}"

        "${MKDIR:-mkdir}" -p "${RELEASES}" "${MODULES_DIR}" /var/cache/nginx/client_temp /var/cache/nginx/proxy_temp /var/cache/nginx/fastcgi_temp /var/cache/nginx/uwsgi_temp /var/cache/nginx/scgi_temp

        if [ ! -d "${MODULES_DIR}/ngx_brotli/.git" ]; then
                log "Cloning ngx_brotli module"
                "${GIT}" clone --depth 1 --recurse-submodules --shallow-submodules \
                        https://github.com "${MODULES_DIR}/ngx_brotli" || die "Failed to clone ngx_brotli"
        fi

        if [ ! -d "${MODULES_DIR}/headers-more-nginx-module/.git" ]; then
                log "Cloning headers-more-nginx-module"
                "${GIT}" clone --depth 1 \
                        https://github.com "${MODULES_DIR}/headers-more-nginx-module" || die "Failed to clone headers-more"
        fi

        log "Configuring and compiling ${NGINX_FLAVOR} ${NGINX_VERSION} (jobs: ${BUILD_JOBS})"
        if ! (
                cd "${SRC_DIR}" || exit 1
                set -- \
                        "--prefix=${RELEASE_DIR}" \
                        "--sbin-path=${RELEASE_DIR}/sbin/nginx" \
                        "--modules-path=${RELEASE_DIR}/modules" \
                        "--conf-path=${CONFIGDIR}/nginx.conf" \
                        "--error-log-path=${LOGDIR}/error.log" \
                        "--http-log-path=${LOGDIR}/access.log" \
                        "--pid-path=/run/nginx.pid" \
                        "--lock-path=/run/nginx.lock" \
                        "--http-client-body-temp-path=/var/cache/nginx/client_temp" \
                        "--http-proxy-temp-path=/var/cache/nginx/proxy_temp" \
                        "--http-fastcgi-temp-path=/var/cache/nginx/fastcgi_temp" \
                        "--http-uwsgi-temp-path=/var/cache/nginx/uwsgi_temp" \
                        "--http-scgi-temp-path=/var/cache/nginx/scgi_temp" \
                        "--user=${NGINX_USER}" \
                        "--group=${NGINX_USER}"

                if [ -r "${NGINX_MANIFEST_FILE}" ]; then
                        CLEAN_MANIFEST="${WORK_DIR}/manifest.clean"
                        "${TR:-tr}" -d '\r' < "${NGINX_MANIFEST_FILE}" \
                                | "${SED:-sed}" -e 's/#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' \
                                | "${GREP:-grep}" -v '^$' > "${CLEAN_MANIFEST}"
                        while IFS= read -r LINE; do set -- "$@" "${LINE}"; done < "${CLEAN_MANIFEST}"
                else
                        set -- "$@" "--with-http_ssl_module" "--with-http_v2_module" "--with-http_v3_module" "--with-http_realip_module" "--with-http_gzip_static_module" "--with-http_stub_status_module" "--with-pcre-jit" "--with-threads" "--with-file-aio"
                fi

                if [ -n "${NGINX_CONFIGURE_OPTS:-}" ]; then
                        # shellcheck disable=SC2086
                        set -- "$@" ${NGINX_CONFIGURE_OPTS}
                fi

                ./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
                "${MAKE}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
                "${MAKE}" install >>"${BUILD_LOG}" 2>&1 || exit 1
        ); then
                "${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
                die "${NGINX_FLAVOR} compilation failed"
        fi

        "${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
        "${CHMOD:-chmod}" -R 755 "${BASE}" "${RELEASES}" "${RELEASE_DIR}"
        "${LN:-ln}" -sfn "${RELEASE_DIR}" "${CURRENT}"
        "${LN:-ln}" -sf "${CURRENT}/sbin/nginx" /usr/sbin/nginx

        if [ -f "${CONFIGDIR}/mime.types.default" ] && [ ! -f "${CONFIGDIR}/mime.types" ]; then
                "${CP:-cp}" "${CONFIGDIR}/mime.types.default" "${CONFIGDIR}/mime.types"
        fi
}

driver_configure_backend() { :; }

driver_register_services() {
        "${CAT:-cat}" > "${UNIT}" <<EOF
[Unit]
Description=${NGINX_FLAVOR} HTTP and reverse proxy server (Source Build)
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=forking
PIDFile=/run/nginx.pid
ExecStartPre=/usr/sbin/nginx -t
ExecStart=/usr/sbin/nginx
ExecReload=/usr/sbin/nginx -s reload
ExecStop=/bin/kill -s QUIT \$MAINPID
TimeoutStopSec=5
KillMode=mixed
PrivateTmp=true
LimitNOFILE=65535

[Install]
WantedBy=multi-user.target
EOF
        "${CHMOD:-chmod}" 644 "${UNIT}"
}
