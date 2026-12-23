#!/bin/sh
#: Name:        nala.sh
#: Purpose:     Modular Apache HTTP Server APT driver via Nala
#: Requires:    ca-certificates curl gnupg
set -eu

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
fi

DPKG_QUERY="${DPKG_QUERY:-$(command -v dpkg-query 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/dpkg-query')}"
NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"

driver_check_dependencies() {
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
	for CMD in "${DPKG_QUERY}" "${GREP:-grep}" "${AWK:-awk}"
	do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing dependency: ${CMD}"
	done
}

driver_check_existing() {
	"${DPKG_QUERY}" -W -f='${db:Status-Abbrev}' "apache2" 2>/dev/null | "${GREP:-grep}" -q '^ii' && die "apache2 already installed" || true
}

driver_acquire_software() {
	"${NALA_WRAPPER}" update || die "Repository update failed"
}

driver_install_software() {
	if [ -n "${APACHE_VERSION}" ]; then
		PKG_VER="$(apt-cache madison apache2 | "${AWK:-awk}" -F'|' -v v="${APACHE_VERSION}" '$2 ~ v {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
		[ -n "${PKG_VER}" ] || die "Version ${APACHE_VERSION} not found in repo"
		"${NALA_WRAPPER}" install -y "apache2=${PKG_VER}" "apache2-utils=${PKG_VER}"
	else
		"${NALA_WRAPPER}" install -y apache2 apache2-utils
	fi
}

driver_configure_backend() {
	a2dismod -f mpm_prefork mpm_worker >/dev/null 2>&1 || true
	a2enmod mpm_event rewrite headers ssl http2 proxy proxy_fcgi setenvif deflate brotli expires >/dev/null 2>&1 || true
}

driver_register_services() { :; }
