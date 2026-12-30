#!/bin/sh
#: Name:        InstallFuse3.sh
#: Purpose:     This script will install fuse3
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallFuse3.sh [options]
#:              InstallFuse3.sh [-h|--help]
###################################################################################
# License Agreement:
# This file is part of The Wintersys Agile Deployment Toolkit.
# The Agile Deployment Toolkit is free software: you can redistribute it and/or modify
# it under the terms of the GNU General Public License as published by
# the Free Software Foundation, either version 3 of the License, or
# (at your option) any later version.
# The Agile Deployment Toolkit is distributed in the hope that it will be useful,
# but WITHOUT ANY WARRANTY; without even the implied warranty of
# MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
# GNU General Public License for more details.
# You should have received a copy of the GNU General Public License
# along with The Agile Deployment Toolkit.  If not, see <http://gnu.org>.
############################################################################
set -e

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
nala_wrapper_script="${HOME}/installation/nala_wrapper.sh"
aptitude_wrapper_script="${HOME}/installation/aptitude_wrapper.sh"
enforce_permissions_script="${HOME}/utilities/security/EnforcePermissions.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
#install_fuse_script="${HOME}/runtime/installedsoftware/InstallFuse.sh"

if [ "${1}" != "" ]
then
	buildos="${1}"
fi

if [ "${buildos}" = "" ]
then
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
else
	BUILDOS="${buildos}"
fi

manager=""
options=""
tail_options=""
if [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "apt" ]
then
	manager="${APT}"
	options="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "apt-get" ]
then
	manager="${APT_GET}"
	options="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "nala" ]
then
	manager="${nala_wrapper_script}"
	tail_options="-y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "aptitude" ]
then
	manager="${aptitude_wrapper_script}"
	options="-y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold'"
fi

export DEBIAN_FRONTEND=noninteractive
install_command="${manager} ${options} install "

count="0"
while [ ! -f /usr/bin/fusermount3 ] && [ "${count}" -lt "5" ]
do
	if [ "${manager}" != "" ]
	then
		if [ "${BUILDOS}" = "ubuntu" ]
		then
			uuid="$(${BLKID} | ${GREP} swap | ${SED} -e 's/.*UUID="//g' -e 's/".*//g')"
			"${ECHO}" "RESUME=UUID=${uuid}" > /etc/initramfs-tools/conf.d/resume
			eval ${install_command} fuse3 ${tail_options}
		fi

		if [ "${BUILDOS}" = "debian" ]
		then
			uuid="$(${BLKID} | ${GREP} swap | ${SED} -e 's/.*UUID="//g' -e 's/".*//g')"
			"${ECHO}" "RESUME=UUID=${uuid}" > /etc/initramfs-tools/conf.d/resume
			eval ${install_command} fuse3 ${tail_options}
		fi
		"${CHOWN}" root:root "${enforce_permissions_script}" "${extract_config_value_script}"
		"${CHMOD}" 755 "${enforce_permissions_script}" "${extract_config_value_script}"
		"${enforce_permissions_script}"
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/bin/fusermount3 ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR FUSE" "I believe that Fuse hasn't installed correctly, please investigate" "ERROR"
#else
	#"${TOUCH}" "${install_fuse_script}"
fi
