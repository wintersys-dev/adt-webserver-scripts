#!/bin/sh
#: Name:        nala.sh
#: Purpose:     APT/Nala installation driver for Apache HTTP Server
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
	if [ -n "${APACHE_VERSION}" ]; then
		PKG_VER="$(apt-cache madison apache2 | "${AWK:-awk}" -F'|' -v v="${APACHE_VERSION}" '$2 ~ v {gsub(/^[ \t]+|[ \t]+$/, "", $2); print $2; exit}')"
		[ -n "${PKG_VER}" ] || die "Apache version ${APACHE_VERSION} not found in APT"
		"${NALA_WRAPPER}" install -y "apache2=${PKG_VER}" || die "Failed to install apache2=${PKG_VER}"
	else
		"${NALA_WRAPPER}" install -y apache2 || die "Failed to install apache2"
	fi
}

driver_configure_backend() {
	# Enable required Apache modules for TLS 1.3, HTTP/2, security headers, rewrites, and PHP-FPM FastCGI
	if command -v a2enmod >/dev/null 2>&1; then
		a2enmod mpm_event ssl http2 headers rewrite proxy proxy_fcgi setenvif >/dev/null 2>&1 || true
		a2dismod mpm_prefork >/dev/null 2>&1 || true
	fi
}

driver_register_services() {
	# Debian/Ubuntu package ships /lib/systemd/system/apache2.service natively
	:
}

