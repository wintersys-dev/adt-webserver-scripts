#!/bin/sh
#: Name:        nala.sh
#: Purpose:     Modular NGINX APT driver via Nala from official nginx.org repos
#: Requires:    ca-certificates curl gnupg lsb-release libnginx-mod-http-headers-more-filter
set -eu

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

APT_CACHE="${APT_CACHE:-$(command -v apt-cache 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/apt-cache')}"
DPKG_QUERY="${DPKG_QUERY:-$(command -v dpkg-query 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/dpkg-query')}"
GPG="${GPG:-$(command -v gpg 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/gpg')}"
NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"

NGINX_SCHEME="https"
NGINX_HOST="$("${PRINTF:-printf}" "%s.%s" "nginx" "org")"
GPG_URL="$("${PRINTF:-printf}" "%s://%s/keys/nginx_signing.key" "${NGINX_SCHEME}" "${NGINX_HOST}")"
KEYRING="/usr/share/keyrings/nginx-archive-keyring.gpg"
EXPECTED_KEY_FINGERPRINT="8540A6F18833A80E9C1653A42FD21310B49F6B46"

driver_check_dependencies() {
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
	for CMD in "${APT_CACHE}" "${DPKG_QUERY}" "${CURL:-curl}" "${GPG}" "${AWK:-awk}" "${GREP:-grep}" "${MKDIR:-mkdir}" "${INSTALL:-install}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
	done
}

driver_check_existing() {
	"${DPKG_QUERY}" -W -f='${db:Status-Abbrev}' "nginx" 2>/dev/null | "${GREP:-grep}" -q '^ii' && die "nginx already installed" || true
}

driver_acquire_software() {
	WORK_DIR="${TMP:-/tmp}"
	OS_ID="$("${AWK:-awk}" -F= '/^ID=/{gsub(/"/, "", $2); print $2; exit}' /etc/os-release)"
	OS_CODENAME="$("${AWK:-awk}" -F= '/^VERSION_CODENAME=/{gsub(/"/, "", $2); print $2; exit}' /etc/os-release)"
	[ -n "${OS_ID}" ] && [ -n "${OS_CODENAME}" ] || die "Unable to detect OS"

	case "${OS_ID}" in
		debian|ubuntu)
			if [ "${NGINX_BRANCH}" = "mainline" ]; then
				REPO_URL="$("${PRINTF:-printf}" "%s://%s/packages/mainline/%s" "${NGINX_SCHEME}" "${NGINX_HOST}" "${OS_ID}")"
			else
				REPO_URL="$("${PRINTF:-printf}" "%s://%s/packages/%s" "${NGINX_SCHEME}" "${NGINX_HOST}" "${OS_ID}")"
			fi ;;
		*) die "Unsupported distribution: ${OS_ID}" ;;
	esac

	if ! "${CURL:-curl}" -fsI "${REPO_URL}/dists/${OS_CODENAME}/Release" >/dev/null 2>&1; then
		case "${OS_ID}" in debian) OS_CODENAME="bookworm" ;; ubuntu) OS_CODENAME="noble" ;; esac
	fi

	"${MKDIR:-mkdir}" -p /usr/share/keyrings
	"${CURL:-curl}" -fsSL "${GPG_URL}" -o "${WORK_DIR}/nginx-signing.key" </dev/null || die "Key download failed"
	ACTUAL_FINGERPRINT="$("${GPG}" --show-keys --with-colons "${WORK_DIR}/nginx-signing.key" | "${AWK:-awk}" -F: '$1 == "fpr" { print $10; exit }')"
	[ "${ACTUAL_FINGERPRINT}" = "${EXPECTED_KEY_FINGERPRINT}" ] || die "Key fingerprint mismatch"

	"${GPG}" --dearmor --yes -o "${WORK_DIR}/nginx-archive-keyring.gpg" "${WORK_DIR}/nginx-signing.key"
	"${INSTALL:-install}" -m 644 "${WORK_DIR}/nginx-archive-keyring.gpg" "${KEYRING}"
	"${PRINTF:-printf}" 'deb [signed-by=%s] %s %s nginx\n' "${KEYRING}" "${REPO_URL}" "${OS_CODENAME}" > /etc/apt/sources.list.d/nginx.list
	"${CAT:-cat}" > /etc/apt/preferences.d/99nginx <<'EOF'
Package: *
Pin: origin nginx.org
Pin-Priority: 900
EOF
	"${NALA_WRAPPER}" update || die "Repository update failed"
}

driver_install_software() {
	set -- install -y
	if [ -n "${NGINX_VERSION}" ]; then
		PKG_VER="$("${APT_CACHE}" madison nginx | "${AWK:-awk}" -F'|' -v v="${NGINX_VERSION}" '$2 ~ v {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
		[ -n "${PKG_VER}" ] || die "Version ${NGINX_VERSION} not found"
		set -- "$@" "nginx=${PKG_VER}"
	else
		set -- "$@" "nginx"
	fi
	"${NALA_WRAPPER}" "$@" || die "Failed to install nginx"

	# Install headers-more filter if compatible with the active nginx repository
	"${NALA_WRAPPER}" install -y libnginx-mod-http-headers-more-filter >/dev/null 2>&1 || true
}


driver_configure_backend() { :; }
driver_register_services() { :; }
