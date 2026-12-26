#!/bin/sh
#: Name:        nala.sh
#: Purpose:     APT/Nala binary package driver for Apache HTTP Server
#: Author:      Peter Winter
#: Date:        26/12/2026
#: Version:     1.4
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

	MODULES_TO_ENABLE=""
	while IFS= read -r MOD || [ -n "${MOD}" ]; do
		MOD="$("${PRINTF:-printf}" '%s' "${MOD}" | "${SED:-sed}" -e 's/[[:space:]]*#.*$//' -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//')"
		[ -n "${MOD}" ] || continue
		if [ -f "/etc/apache2/mods-available/${MOD}.load" ]; then
			MODULES_TO_ENABLE="${MODULES_TO_ENABLE} ${MOD}"
		fi
	done < "${APACHE_MODULES_MANIFEST}"

	[ -n "${MODULES_TO_ENABLE}" ] || die "No loadable modules found from ${APACHE_MODULES_MANIFEST}"
	# shellcheck disable=SC2086
	a2enmod ${MODULES_TO_ENABLE} >/dev/null || die "Failed to enable Apache modules from ${APACHE_MODULES_MANIFEST}"

	APACHE_BIN="/usr/sbin/apache2"
}

driver_register_services() {
	"${RM:-rm}" -f "${UNIT}"
}



