#!/bin/sh
#: Name:        nala.sh
#: Purpose:     APT/Nala binary package driver for Apache HTTP Server
#: Author:      Peter Winter
#: Date:        26/12/2026
#: Version:     1.3
#: Requires:    ca-certificates openssl

APACHE_MODULES_MANIFEST="${APACHE_MODULES_MANIFEST:-${SCRIPT_DIR}/manifests/modules.manifest}"

driver_check_dependencies() {
	NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
	[ -r "${APACHE_MODULES_MANIFEST}" ] || die "Missing Apache modules manifest: ${APACHE_MODULES_MANIFEST}"
}

driver_check_existing() {
	if dpkg-query -W -f='${Status}' apache2 2>/dev/null | "${GREP:-grep}" -q "install ok installed"; then
		die "apache2 package is already installed."
	fi
}

driver_acquire_software() {
	"${NALA_WRAPPER}" update || die "nala update failed"
}

driver_install_software() {
	log "Installing Apache HTTP Server via nala"
	DEBIAN_FRONTEND=noninteractive "${NALA_WRAPPER}" install \
		--no-install-recommends \
		-o DPkg::Options::="--force-unsafe-io" \
		-o DPkg::Options::="--force-confmiss" \
		-y apache2 || die "Failed to install apache2"

	a2dismod mpm_prefork mpm_worker >/dev/null 2>&1 || true

	MODULES_LIST="$("${GREP:-grep}" -v '^[[:space:]]*#' "${APACHE_MODULES_MANIFEST}" | "${GREP:-grep}" -v '^[[:space:]]*$' | "${TR:-tr}" '\n' ' ')"
	[ -n "${MODULES_LIST}" ] || die "No modules defined in ${APACHE_MODULES_MANIFEST}"

	# shellcheck disable=SC2086
	a2enmod ${MODULES_LIST} >/dev/null 2>&1 || die "Failed to enable Apache modules from ${APACHE_MODULES_MANIFEST}"

	APACHE_BIN="/usr/sbin/apache2"
}

driver_register_services() {
	"${RM:-rm}" -f "${UNIT}"
}


