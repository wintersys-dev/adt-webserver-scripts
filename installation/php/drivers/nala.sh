#!/bin/sh
#: Name:        nala.sh
#: Purpose:     APT/Nala + Sury/Ondrej installation driver for PHP
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     1.0
#: Requires:    ca-certificates curl gnupg lsb-release

driver_check_dependencies() {
	NALA_WRAPPER="${NALA_WRAPPER:-${HOME}/installation/nala_wrapper.sh}"
	[ -x "${NALA_WRAPPER}" ] || die "Missing nala_wrapper.sh: ${NALA_WRAPPER}"
}

driver_check_existing() {
	if dpkg-query -W -f='${db:Status-Abbrev}' "${PHP_PREFIX}-cli" 2>/dev/null | "${GREP:-grep}" -q '^ii'; then
		die "${PHP_PREFIX}-cli is already installed"
	fi
}

driver_acquire_software() {
	if apt-cache show "${PHP_PREFIX}-cli" >/dev/null 2>&1; then
		log "${PHP_PREFIX} is already available in configured repositories"
		return 0
	fi

	[ -r /etc/os-release ] || die "Cannot detect OS: /etc/os-release missing"
	OS_ID="$("${AWK:-awk}" -F= '/^ID=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
	OS_CODENAME="$("${AWK:-awk}" -F= '/^VERSION_CODENAME=/{gsub(/"/,"",$2); print $2}' /etc/os-release)"
	[ -n "${OS_CODENAME}" ] || die "Could not determine VERSION_CODENAME from /etc/os-release"

	case "${OS_ID}" in
		debian)
			SOURCES_TPL="${TEMPLATE_DIR}/php.sources.tpl"
			[ -r "${SOURCES_TPL}" ] || die "Missing Sury repository template: ${SOURCES_TPL}"
			log "Adding Ondrej Sury PHP repository for Debian (${OS_CODENAME})"
			"${NALA_WRAPPER}" install --no-install-recommends -y ca-certificates apt-transport-https
			"${MKDIR:-mkdir}" -p /usr/share/keyrings
			SURY_HOST="packages.sury.org"
			SURY_PATH="/php"
			"${WGET:-wget}" -qO /usr/share/keyrings/deb.sury.org-php.gpg "https://${SURY_HOST}${SURY_PATH}/apt.gpg" \
				|| die "Failed to download Sury GPG key"
			"${CHMOD:-chmod}" 644 /usr/share/keyrings/deb.sury.org-php.gpg

			"${SED:-sed}" \
				-e "s|__SURY_HOST__|${SURY_HOST}|g" \
				-e "s|__SURY_PATH__|${SURY_PATH}|g" \
				-e "s|__OS_CODENAME__|${OS_CODENAME}|g" \
				"${SOURCES_TPL}" > /etc/apt/sources.list.d/php.sources
			"${CHMOD:-chmod}" 644 /etc/apt/sources.list.d/php.sources
			;;
		ubuntu)
			log "Adding ppa:ondrej/php repository for Ubuntu (${OS_CODENAME})"
			command -v add-apt-repository >/dev/null 2>&1 \
				|| "${NALA_WRAPPER}" install --no-install-recommends -y software-properties-common
			LC_ALL=C.UTF-8 add-apt-repository -y ppa:ondrej/php </dev/null \
				|| die "Failed to add ppa:ondrej/php"
			;;
		*)
			die "Unsupported OS for automatic PHP repository setup: ${OS_ID}"
			;;
	esac

	"${NALA_WRAPPER}" update
	apt-cache show "${PHP_PREFIX}-cli" >/dev/null 2>&1 \
		|| die "${PHP_PREFIX}-cli still not found after adding PHP repository"
}

driver_install_software() {
	log "Installing ${PHP_PREFIX} core and extensions via nala"
	PKGS=""
	ALL_EXTS="${CORE_EXTENSIONS},${EXTENSIONS}"
	[ "${CLI_ONLY}" -eq 0 ] && ALL_EXTS="${ALL_EXTS},fpm"

	OLD_IFS="${IFS}"
	IFS=','
	for EXT in ${ALL_EXTS}; do
		EXT="$("${PRINTF:-printf}" '%s' "${EXT}" | "${SED:-sed}" 's/^[[:space:]]*//;s/[[:space:]]*$//')"
		[ -n "${EXT}" ] || continue
		case " ${PKGS} " in
			*" ${PHP_PREFIX}-${EXT} "*) ;;
			*) PKGS="${PKGS} ${PHP_PREFIX}-${EXT}" ;;
		esac
	done
	IFS="${OLD_IFS}"

	"${NALA_WRAPPER}" install --no-install-recommends -y ${PKGS}

	command -v update-alternatives >/dev/null 2>&1 && update-alternatives --set php "/usr/bin/${PHP_PREFIX}" >/dev/null 2>&1 || true
	command -v phpenmod >/dev/null 2>&1 && phpenmod -v "${MAJOR_MINOR}" ALL >/dev/null 2>&1 || true


	if [ "${CLI_ONLY}" -eq 0 ]; then
		"${LN:-ln}" -sf "/usr/sbin/${PHP_PREFIX}-fpm" /usr/sbin/php-fpm
	fi
}

driver_register_services() {
	[ "${CLI_ONLY}" -eq 0 ] || return 0
	"${LN:-ln}" -sf "/lib/systemd/system/${PHP_PREFIX}-fpm.service" "${UNIT}"
}
