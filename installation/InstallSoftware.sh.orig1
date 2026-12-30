#!/bin/sh
#: Name:        InstallSoftware.sh
#: Purpose:     Core software installer orchestrator with golden-snapshot fast-path.
#:              When /etc/wintersys-installedsoftware.manifest exists, skips OS/binary
#:              package installs and runs only runtime identity, datastore, app & vhost setup.
#: Author:      Peter Winter
#: Date:        30/12/2026
#: Version:     2.1
set -eu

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
install_log="${HOME}/logs/installation/core_install-$("${DATE:-date}" +%Y%m%d%H%M%S).log"
install_log_optional="${HOME}/logs/installation/optional_install-$("${DATE:-date}" +%Y%m%d%H%M%S).log"
initialise_datastore_settings_script="${HOME}/services/datastore/InitialiseDatastoreSettings.sh"

# Golden-snapshot fast-path: skip OS package installs and run runtime configuration only
if [ -r /etc/wintersys-installedsoftware.manifest ]
then
	"${PRINTF:-printf}" "SNAPSHOT FAST-PATH DETECTED: Restoring software markers and configuring runtime services...\n"

	"${MKDIR:-mkdir}" -p "${HOME}/runtime/installedsoftware"
	while IFS= read -r MARKER_NAME || [ -n "${MARKER_NAME}" ]
	do
		[ -n "${MARKER_NAME}" ] && "${TOUCH:-touch}" "${HOME}/runtime/installedsoftware/${MARKER_NAME}"
	done < /etc/wintersys-installedsoftware.manifest

	"${initialise_datastore_settings_script}" >>"${install_log}" 2>&1

	HOST_NAME="$("${HOSTNAME:-hostname}")"
	case "${HOST_NAME}" in
		ws-*)
			"${HOME}/application/InstallApplication.sh" >>"${install_log_optional}" 2>&1
			if [ "$("${check_build_style_script}" 'PHP:')" = "1" ]
			then
				"${HOME}/installation/InstallApplicationLanguage.sh" >>"${install_log_optional}" 2>&1
			fi
			"${HOME}/installation/InstallWebserver.sh" >>"${install_log_optional}" 2>&1
			;;
		rp-*)
			"${HOME}/installation/InstallReverseProxy.sh" >>"${install_log_optional}" 2>&1
			;;
		*-auth-*)
			if [ "$("${check_build_style_script}" 'PHP:')" = "1" ]
			then
				"${HOME}/installation/InstallApplicationLanguage.sh" >>"${install_log_optional}" 2>&1
			fi
			"${HOME}/installation/InstallAuthenticator.sh" >>"${install_log_optional}" 2>&1
			;;
	esac

	"${PRINTF:-printf}" "SNAPSHOT FAST-PATH COMPLETE.\n"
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

