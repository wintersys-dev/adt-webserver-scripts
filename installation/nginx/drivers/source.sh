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
                KEY_URLS="${PROTO}${HOST}.${TLD}/keys/nginx_signing.key ${PROTO}${HOST}.${TLD}/keys/arut.key"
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
                SIGNER_KEY="$(GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --status-fd 1 --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" 2>/dev/null | "${AWK:-awk}" '/\[GNUPG:\] NO_PUBKEY/ {print $3; exit}')"
                [ -n "${SIGNER_KEY}" ] && GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --keyserver "${KEYSERVER_URL}" --recv-keys "${SIGNER_KEY}" >/dev/null 2>&1 || true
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
        "${MKDIR:-mkdir}" -p "${RELEASE_DIR}"

        BUILD_JOBS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"

        log "Configuring and compiling ${NGINX_FLAVOR} ${NGINX_VERSION} using ${NGINX_MANIFEST_FILE} (jobs: ${BUILD_JOBS})"
        if ! (
                cd "${SRC_DIR}" || exit 1
                set -- \
                        --prefix="${RELEASE_DIR}" \
                        --sbin-path="${RELEASE_DIR}/sbin/nginx" \
                        --modules-path="${RELEASE_DIR}/modules" \
                        --conf-path="${CONFIG_FILE}" \
                        --error-log-path="${LOGDIR}/error.log" \
                        --http-log-path="${LOGDIR}/access.log" \
                        --pid-path=/run/nginx.pid \
                        --lock-path=/run/lock/nginx.lock \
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
                        case "${LINE}" in
                                --with-cc-opt=*|--with-ld-opt=*)
                                        KEY="${LINE%%=*}"
                                        VAL="${LINE#*=}"
                                        VAL="$("${PRINTF:-printf}" '%s' "${VAL}" | "${SED:-sed}" -e "s/^['\"]//" -e "s/['\"]$//")"
                                        set -- "$@" "${KEY}=${VAL}"
                                        ;;
                                --add-module=*|--add-dynamic-module=*)
                                        MOD_DIR="${LINE#*=}"
                                        if [ -r "${MOD_DIR}/config" ]; then
                                                set -- "$@" "${LINE}"
                                        else
                                                "${PRINTF:-printf}" "Skipping missing module directory: %s\n" "${MOD_DIR}"
                                        fi
                                        ;;
                                *)
                                        eval "set -- \"\$@\" ${LINE}"
                                        ;;
                        esac
                done < "${NGINX_MANIFEST_FILE}"

                ./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
                TOTAL_OBJS="$("${GREP:-grep}" -c '\.o:' objs/Makefile 2>/dev/null || "${PRINTF:-printf}" '240')"
                "${PRINTF:-printf}" "Configure complete (%s objects); compiling...\n" "${TOTAL_OBJS}"

                stdbuf -oL -eL "${MAKE:-make}" -j"${BUILD_JOBS}" 2>&1 \
                        | stdbuf -oL "${AWK:-awk}" -v logf="${BUILD_LOG}" -v total="${TOTAL_OBJS}" '
                                {
                                        print $0 >> logf
                                        fflush(logf)
                                }
                                / -o objs\/.*\.o / {
                                        done++
                                        pct = int((done * 100) / total)
                                        if (pct > 100) pct = 100
                                        if (pct >= last + 20 || pct == 100) {
                                                printf "[%3d%%] Compiled %d / %d objects\n", pct, done, total
                                                fflush()
                                                system("")
                                                last = pct
                                        }
                                }
                        '

                # Ensure the binary was actually produced inside the POSIX pipeline
                [ -x objs/nginx ] || exit 1

                "${PRINTF:-printf}" "Installing compiled binaries...\n"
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
