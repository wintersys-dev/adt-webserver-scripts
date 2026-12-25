#!/bin/sh
#: Name:        nala.sh
#: Purpose:     APT/Nala installation driver for Lighttpd
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.0
#: Requires:    ca-certificates curl gnupg lsb-release

driver_check_dependencies() {
	NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
}

driver_check_existing() {
	:
}

driver_acquire_software() {
	:
}

driver_install_software() {
	"${NALA_WRAPPER}" update || die "Package index update failed"
	if [ -n "${LIGHTTPD_VERSION}" ]; then
		PKG_VER="$(apt-cache madison lighttpd | "${AWK:-awk}" -F'|' -v v="${LIGHTTPD_VERSION}" '$2 ~ v {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
		[ -n "${PKG_VER}" ] || die "Lighttpd version ${LIGHTTPD_VERSION} not found in APT"
		"${NALA_WRAPPER}" install -y "lighttpd=${PKG_VER}" lighttpd-mod-openssl || die "Failed to install lighttpd=${PKG_VER}"
	else
		"${NALA_WRAPPER}" install -y lighttpd lighttpd-mod-openssl || die "Failed to install lighttpd"
	fi
}

driver_configure_backend() {
	:
}

driver_register_services() {
	# Debian/Ubuntu package ships /lib/systemd/system/lighttpd.service natively
	:
}

