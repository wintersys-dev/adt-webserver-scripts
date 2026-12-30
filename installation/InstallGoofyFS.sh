#!/bin/sh
#: Name:        InstallGoofyFS.sh
#: Purpose:     This will install Goofys
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallGoofyFS.sh [options]
#:              InstallGoofyFS.sh [-h|--help]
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
install_lib_fuse2_script="${HOME}/installation/InstallLibFuse2.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
clone_repository_script="${HOME}/services/git/CloneRepository.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
#install_goofy_fs_script="${HOME}/runtime/installedsoftware/InstallGoofyFS.sh"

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

cwd="$(${PWD})"

count="0"
while [ ! -f /usr/bin/goofys ] && [ "${count}" -lt "5" ]
do
	if [ "${BUILDOS}" = "ubuntu" ]
	then
		"${install_lib_fuse2_script}" ${BUILDOS}
		if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof:binary')" = "1" ]
		then
			"${WGET}" -O "${GOOFYS}" https://github.com/kahing/goofys/releases/latest/download/goofys
			"${CHMOD}" 755 "${GOOFYS}"
		fi

		if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof:source')" = "1" ]
		then
			#	${HOME}/installation/InstallGo.sh ${BUILDOS}
			cd /opt
			"${clone_repository_script}" "kahing" "master" "/opt" "github" "goofys"
			cd goofys
			"${GIT}" submodule init
			"${GIT}" submodule update
			"${GO}" install
			"${CP}" ${HOME}/go/bin/goofys /usr/bin
			cd ..
			"${RM}" -r goofys
			cd ${cwd}
		fi
	fi

	if [ "${BUILDOS}" = "debian" ]
	then
		"${install_lib_fuse2_script}" ${BUILDOS}
		if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof:binary')" = "1" ]
		then
			"${WGET}" -O "${GOOFYS}" https://github.com/kahing/goofys/releases/latest/download/goofys
			"${CHMOD}" 755 "${GOOFYS}"
		fi
		if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof:source')" = "1" ]
		then
			#	${HOME}/installation/InstallGo.sh ${BUILDOS}
			cd /opt
			"${clone_repository_script}" "kahing" "master" "/opt" "github" "goofys"
			cd goofys
			"${GIT}" submodule init
			"${GIT}" submodule update
			"${GO}" install
			"${CP}" ${HOME}/go/bin/goofys /usr/bin
			cd ..
			"${RM}" -r goofys
			cd ${cwd}
		fi
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/bin/goofys ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR GOOFYS" "I believe that goofys hasn't installed correctly, please investigate" "ERROR"
#else
#	"${TOUCH}" "${install_goofy_fs_script}"
fi
