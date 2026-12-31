#!/bin/sh
#: Name:        InstallSoftware.sh
#: Purpose:     Core software installer orchestrator with /etc/wintersys-golden-image fast-path
#:              and post-build AuditInstalledSoftware.sh marker generation.
#: Author:      Peter Winter
#: Date:        30/12/2026
#: Version:     2.2
set -eu
set -x

if [ -r /home/homedir.dat ]
then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]
then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

if [ ! -d "${HOME}/logs/installation" ]
then
	"${MKDIR:-mkdir}" -p "${HOME}/logs/installation"
fi

check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
nala_wrapper="${HOME}/installation/nala_wrapper.sh"
initialise_datastore_settings_script="${HOME}/services/datastore/InitialiseDatastoreSettings.sh"
audit_installed_software_script="${HOME}/installation/AuditInstalledSoftware.sh"
install_log="${HOME}/logs/installation/core_install-$("${DATE:-date}" +%Y%m%d%H%M%S).log"
install_log_optional="${HOME}/logs/installation/optional_install-$("${DATE:-date}" +%Y%m%d%H%M%S).log"


trap '[ -r "${audit_installed_software_script}" ] && /bin/sh "${audit_installed_software_script}" >>"${install_log}" 2>&1 || true' EXIT


# Golden-snapshot fast-path: skip OS/binary installs and run runtime configuration only
if [ -f /etc/wintersys-golden-image ]
then
	"${PRINTF:-printf}" "GOLDEN IMAGE DETECTED: Running fast-track runtime configuration...\n"

	"${initialise_datastore_settings_script}" >>"${install_log}" 2>&1

	HOST_NAME="$("${HOSTNAME:-hostname}")"
	case "${HOST_NAME}" in
		ws-*|*-ws-*)
			#"${HOME}/application/InstallApplication.sh" >>"${install_log_optional}" 2>&1
		#	if [ "$("${check_build_style_script}" 'PHP:')" = "1" ]
	#		then
				"${HOME}/installation/InstallApplicationLanguage.sh" >>"${install_log_optional}" 2>&1
	#		fi
			"${HOME}/installation/InstallWebserver.sh" >>"${install_log_optional}" 2>&1
			"${HOME}/application/InstallApplication.sh" >>"${install_log_optional}" 2>&1
			;;
		rp-*|*-rp-*)
			"${HOME}/installation/InstallReverseProxy.sh" >>"${install_log_optional}" 2>&1
			;;
		auth-*|*-auth-*)
	#		if [ "$("${check_build_style_script}" 'PHP:')" = "1" ]
	#		then
				"${HOME}/installation/InstallApplicationLanguage.sh" >>"${install_log_optional}" 2>&1
	#		fi
			"${HOME}/installation/InstallAuthenticator.sh" >>"${install_log_optional}" 2>&1
			;;
	esac

	"${PRINTF:-printf}" "GOLDEN IMAGE FAST-TRACK COMPLETE.\n"
	exit 0
fi

# Standard fresh-build installation flow
"${PRINTF:-printf}" "INSTALLING BASE SOFTWARE, status of the upgrade process is located at %s\n" "${install_log}"
"${PRINTF:-printf}" "THIS WILL TAKE A FEW MINUTES, PLEASE WAIT\n"

"${nala_wrapper}" update >>"${install_log}" 2>&1
"${nala_wrapper}" install -y nala eatmydata apt-utils >>"${install_log}" 2>&1

if [ "$("${check_build_style_script}" 'FIREWALL:ufw')" = "1" ]
then
	"${HOME}/installation/InstallUFW.sh" >>"${install_log}" 2>&1
elif [ "$("${check_build_style_script}" 'FIREWALL:iptables')" = "1" ]
then
	"${HOME}/installation/InstallIPTables.sh" >>"${install_log}" 2>&1
fi

"${nala_wrapper}" install -y --no-install-recommends curl jq psmisc s3cmd rclone python3 python3-venv python3-pip >>"${install_log}" 2>&1

"${HOME}/installation/InstallS5CMD.sh" >>"${install_log}" 2>&1
"${initialise_datastore_settings_script}" >>"${install_log}" 2>&1
"${HOME}/installation/InstallBaseSoftwarePackages.sh" >>"${install_log}" 2>&1
"${HOME}/installation/InstallOptionalSoftware.sh" >>"${install_log_optional}" 2>&1

"${PRINTF:-printf}" "STANDARD FRESH BUILD COMPLETED.\n"
exit 0
