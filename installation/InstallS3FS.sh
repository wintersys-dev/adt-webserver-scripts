#!/bin/sh
#: Name:        InstallS3FS.sh
#: Purpose:     This script will install the s3fs system
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallS3FS.sh [options]
#:              InstallS3FS.sh [-h|--help]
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
if [ -r /home/homedir.dat ]
then
	HOME="$(cat /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

	if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
	then
		"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
		exit 0
	fi

fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
aptitude_wrapper_script="${HOME}/installation/aptitude_wrapper.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
clone_repository_script="${HOME}/services/git/CloneRepository.sh"
autogen_script="./autogen.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
install_s3_fs_script="${HOME}/runtime/installedsoftware/InstallS3FS.sh"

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
	manager="${NALA}"
	tail_options="-y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "aptitude" ]
then
	manager="${aptitude_wrapper_script}"
	options="-y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold'"
fi

export DEBIAN_FRONTEND=noninteractive
install_command="${manager} ${options} install "

count="0"
while [ ! -f /usr/bin/s3fs ] && [ "${count}" -lt "5" ]
do
	if [ "${manager}" != "" ]
	then
		if [ "${BUILDOS}" = "ubuntu" ]
		then
			if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs:repo')" = "1" ]
			then
				eval ${install_command} libfuse3-dev s3fs ${tail_options}
			fi
			if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs:source')" = "1" ]
			then
				${install_command} build-essential git libfuse-dev libcurl4-openssl-dev libxml2-dev automake libtool ${tail_options}
				${install_command} pkg-config libssl-dev libfuse3-dev ${tail_options}
				"${clone_repository_script}" "s3fs-fuse" "master" "." "github" "s3fs-fuse"
				cd s3fs-fuse/
				"${autogen_script}"
				./configure --prefix=/usr --with-openssl
				"${MAKE}"
				"${MAKE}" install
				cd ..
				"${RM}" -r ./s3fs-fuse
			fi
		fi

		if [ "${BUILDOS}" = "debian" ]
		then
			if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs:repo')" = "1" ]
			then
				eval ${install_command} libfuse3-dev s3fs	 ${tail_options}
			fi

			if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs:source')" = "1" ]
			then
				#  ${install_command} media-types
				#  ${install_command} mime-support
				${install_command} build-essential git libfuse-dev libcurl4-openssl-dev libxml2-dev automake libtool ${tail_options}
				${install_command} pkg-config libssl-dev libfuse3-dev ${tail_options}
				"${clone_repository_script}" "s3fs-fuse" "master" "." "github" "s3fs-fuse"
				cd s3fs-fuse/
				"${autogen_script}"
				./configure --prefix=/usr --with-openssl
				"${MAKE}"
				"${MAKE}" install
				cd ..
				"${RM}" -r ./s3fs-fuse
			fi
		fi
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/bin/s3fs ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR S3FS" "I believe that s3fs hasn't installed correctly, please investigate" "ERROR"
else
	"${TOUCH}" "${install_s3_fs_script}"
fi
