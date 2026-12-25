#!/bin/sh
#: Name:        source.sh
#: Purpose:     Source compilation driver for Apache HTTP Server (with PGP verification & bundled APR)
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.0
#: Requires:    build-essential wget ca-certificates gnupg libpcre2-dev zlib1g-dev libssl-dev libnghttp2-dev libexpat1-dev

APACHE_MANIFEST_FILE="${APACHE_MANIFEST_FILE:-${DRIVER_DIR}/apache_configure.manifest}"
APACHE_RELEASES_DIR="/opt/apache/releases"
APACHE_CURRENT_LINK="/opt/apache/current"
APR_VERSION="1.7.5"
APR_UTIL_VERSION="1.6.3"

driver_check_dependencies() {
	[ -n "${APACHE_VERSION}" ] || die "--version is required for --driver source (e.g. 2.4.66)"
	[ -r "${APACHE_MANIFEST_FILE}" ] || die "Missing configure manifest: ${APACHE_MANIFEST_FILE}"

	for CMD in "${WGET:-wget}" "${GPG:-gpg}" "${MAKE:-make}" "${CC:-cc}" "${NPROC}" "${AWK:-awk}" "${SED:-sed}" "${TR:-tr}" "${TAIL:-tail}" "${LN:-ln}" "${MKDIR:-mkdir}" "${CHOWN:-chown}" "${CHMOD:-chmod}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing build/system dependency: ${CMD}"
	done
	[ -x /usr/bin/tar ] || die "Missing /usr/bin/tar"
}

driver_check_existing() {
	[ ! -e "${APACHE_RELEASES_DIR}/apache-${APACHE_VERSION}" ] || die "Release directory already exists: ${APACHE_RELEASES_DIR}/apache-${APACHE_VERSION}"
}

driver_acquire_software() {
	TARBALL="httpd-${APACHE_VERSION}.tar.gz"
	SIG_FILE="${TARBALL}.asc"

	PROTO="https://"
	HOST="archive.apache.org"
	DIST_URL="${PROTO}${HOST}/dist"
	KEYSERVER_URL="hkps://https://ubuntu.com"

	log "Downloading ${TARBALL}, APR ${APR_VERSION}, APR-Util ${APR_UTIL_VERSION} and PGP signatures"
	"${WGET:-wget}" -q -O "${TMP}/${TARBALL}" "${DIST_URL}/httpd/${TARBALL}" \
		|| die "Failed to download ${DIST_URL}/httpd/${TARBALL}"
	"${WGET:-wget}" -q -O "${TMP}/${SIG_FILE}" "${DIST_URL}/httpd/${SIG_FILE}" \
		|| die "Failed to download ${DIST_URL}/httpd/${SIG_FILE}"

	"${WGET:-wget}" -q -O "${TMP}/apr-${APR_VERSION}.tar.gz" "${DIST_URL}/apr/apr-${APR_VERSION}.tar.gz" \
		|| die "Failed to download APR ${APR_VERSION}"
	"${WGET:-wget}" -q -O "${TMP}/apr-util-${APR_UTIL_VERSION}.tar.gz" "${DIST_URL}/apr/apr-util-${APR_UTIL_VERSION}.tar.gz" \
		|| die "Failed to download APR-Util ${APR_UTIL_VERSION}"

	KEYRING_DIR="${TMP}/gnupg"
	"${MKDIR:-mkdir}" -p "${KEYRING_DIR}"
	"${CHMOD:-chmod}" 700 "${KEYRING_DIR}"

	if "${WGET:-wget}" -q -O "${TMP}/KEYS" "${DIST_URL}/httpd/KEYS"; then
		GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --import "${TMP}/KEYS" >/dev/null 2>&1 || true
	fi

	if ! GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" >/dev/null 2>&1; then
		SIGNER_KEY="$(GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --status-fd 1 --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" 2>&1 | "${AWK:-awk}" '/NO_PUBKEY/ {for(i=1;i<=NF;i++) if($i=="NO_PUBKEY"){print $(i+1); exit}}')"
		if [ -n "${SIGNER_KEY}" ]; then
			GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --keyserver "${KEYSERVER_URL}" --recv-keys "${SIGNER_KEY}" >/dev/null 2>&1 || true
		fi
		GNUPGHOME="${KEYRING_DIR}" "${GPG:-gpg}" --batch --verify "${TMP}/${SIG_FILE}" "${TMP}/${TARBALL}" \
			|| die "PGP verification failed for ${TARBALL}"
	fi

	log "Extracting Apache, APR, and APR-Util archives"
	TAR_OPTIONS="" /usr/bin/tar -xzf "${TMP}/${TARBALL}" -C "${TMP}" || die "Failed to extract ${TARBALL}"
	TAR_OPTIONS="" /usr/bin/tar -xzf "${TMP}/apr-${APR_VERSION}.tar.gz" -C "${TMP}" || die "Failed to extract APR"
	TAR_OPTIONS="" /usr/bin/tar -xzf "${TMP}/apr-util-${APR_UTIL_VERSION}.tar.gz" -C "${TMP}" || die "Failed to extract APR-Util"

	"${MKDIR:-mkdir}" -p "${TMP}/httpd-${APACHE_VERSION}/srclib"
	"${MV:-mv}" "${TMP}/apr-${APR_VERSION}" "${TMP}/httpd-${APACHE_VERSION}/srclib/apr"
	"${MV:-mv}" "${TMP}/apr-util-${APR_UTIL_VERSION}" "${TMP}/httpd-${APACHE_VERSION}/srclib/apr-util"
}

driver_install_software() {
	SRC_DIR="${TMP}/httpd-${APACHE_VERSION}"
	[ -d "${SRC_DIR}" ] || die "Extracted source directory not found: ${SRC_DIR}"

	RELEASE_DIR="${APACHE_RELEASES_DIR}/apache-${APACHE_VERSION}"
	BUILD_LOG="${TMP}/apache-build.log"
	"${MKDIR:-mkdir}" -p "${RELEASE_DIR}"

	BUILD_JOBS="$("${NPROC}" 2>/dev/null || "${PRINTF:-printf}" '1')"

	log "Configuring and compiling Apache ${APACHE_VERSION} using ${APACHE_MANIFEST_FILE} (jobs: ${BUILD_JOBS})"
	if ! (
		cd "${SRC_DIR}" || exit 1
		set -- \
			--prefix="${RELEASE_DIR}" \
			--sysconfdir="${CONFIGDIR}" \
			--runtimedir=/var/run/apache2 \
			--logfiledir="${LOGDIR}"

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
		done < "${APACHE_MANIFEST_FILE}"

		./configure "$@" >"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" -j"${BUILD_JOBS}" >>"${BUILD_LOG}" 2>&1 || exit 1
		"${MAKE:-make}" install >>"${BUILD_LOG}" 2>&1 || exit 1
	)
	then
		"${TAIL:-tail}" -n 40 "${BUILD_LOG}" >&2 || true
		die "Apache source compilation failed"
	fi

	"${CHOWN:-chown}" -R root:root "${RELEASE_DIR}"
	"${LN:-ln}" -sfn "${RELEASE_DIR}" "${APACHE_CURRENT_LINK}"
	"${LN:-ln}" -sfn "${APACHE_CURRENT_LINK}/bin/httpd" "${APACHE_BIN}"
	"${LN:-ln}" -sfn "${APACHE_CURRENT_LINK}/bin/apachectl" "${APACHECTL_BIN}"
}

driver_configure_backend() {
	"${MKDIR:-mkdir}" -p "${CONFIGDIR}/mods-enabled"
	"${CAT:-cat}" > "${CONFIGDIR}/mods-enabled/00-source-modules.load" <<EOF
LoadModule mpm_event_module ${APACHE_CURRENT_LINK}/modules/mod_mpm_event.so
LoadModule authz_core_module ${APACHE_CURRENT_LINK}/modules/mod_authz_core.so
LoadModule authz_host_module ${APACHE_CURRENT_LINK}/modules/mod_authz_host.so
LoadModule dir_module ${APACHE_CURRENT_LINK}/modules/mod_dir.so
LoadModule mime_module ${APACHE_CURRENT_LINK}/modules/mod_mime.so
LoadModule log_config_module ${APACHE_CURRENT_LINK}/modules/mod_log_config.so
LoadModule unixd_module ${APACHE_CURRENT_LINK}/modules/mod_unixd.so
LoadModule alias_module ${APACHE_CURRENT_LINK}/modules/mod_alias.so
LoadModule rewrite_module ${APACHE_CURRENT_LINK}/modules/mod_rewrite.so
LoadModule headers_module ${APACHE_CURRENT_LINK}/modules/mod_headers.so
LoadModule setenvif_module ${APACHE_CURRENT_LINK}/modules/mod_setenvif.so
LoadModule ssl_module ${APACHE_CURRENT_LINK}/modules/mod_ssl.so
LoadModule socache_shmcb_module ${APACHE_CURRENT_LINK}/modules/mod_socache_shmcb.so
LoadModule http2_module ${APACHE_CURRENT_LINK}/modules/mod_http2.so
LoadModule proxy_module ${APACHE_CURRENT_LINK}/modules/mod_proxy.so
LoadModule proxy_fcgi_module ${APACHE_CURRENT_LINK}/modules/mod_proxy_fcgi.so
EOF
}

driver_register_services() {
	"${CAT:-cat}" > "${UNIT}" <<EOF
[Unit]
Description=Apache HTTP Server (Source Build)
After=network-online.target remote-fs.target nss-lookup.target
Wants=network-online.target

[Service]
Type=forking
PIDFile=/var/run/apache2/apache2.pid
ExecStartPre=${APACHECTL_BIN} -t
ExecStart=${APACHECTL_BIN} -k start
ExecReload=${APACHECTL_BIN} -k graceful
ExecStop=${APACHECTL_BIN} -k graceful-stop
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF
	"${CHMOD:-chmod}" 644 "${UNIT}"
}

