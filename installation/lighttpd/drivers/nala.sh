#!/bin/sh
#: Name:        nala.sh
#: Purpose:     Modular Lighttpd APT driver via Nala
#: Requires:    ca-certificates curl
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
	"${DPKG_QUERY}" -W -f='${db:Status-Abbrev}' "lighttpd" 2>/dev/null | "${GREP:-grep}" -q '^ii' && die "lighttpd already installed" || true
}

driver_acquire_software() {
	"${NALA_WRAPPER}" update || die "Repository update failed"
}

driver_install_software() {
	if [ -n "${LIGHTTPD_VERSION}" ]; then
		PKG_VER="$(apt-cache madison lighttpd | "${AWK:-awk}" -F'|' -v v="${LIGHTTPD_VERSION}" '$2 ~ v {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
		[ -n "${PKG_VER}" ] || die "Version ${LIGHTTPD_VERSION} not found in repo"
		"${NALA_WRAPPER}" install -y "lighttpd=${PKG_VER}" "lighttpd-mod-openssl=${PKG_VER}" "lighttpd-mod-deflate=${PKG_VER}"
	else
		"${NALA_WRAPPER}" install -y lighttpd lighttpd-mod-openssl lighttpd-mod-deflate
	fi
}

driver_configure_backend() { :; }
driver_register_services() { :; }
