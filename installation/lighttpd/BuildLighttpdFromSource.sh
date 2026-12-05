#!/bin/sh
#: Name:        BuildLighttpdFromSource.sh
#: Purpose:     This will install and compile lighttpd from source code. This has the advantage that its
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       BuildLighttpdFromSource.sh [options]
#:              BuildLighttpdFromSource.sh [-h|--help]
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
clone_repository_script="${HOME}/services/git/CloneRepository.sh"
autogen_script="./autogen.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
install_lighttpd_script="${HOME}/runtime/installedsoftware/InstallLighttpd.sh"

export HOME=$("${CAT}" /home/homedir.dat)
BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"

cwd="$(${PWD})"

cd /usr/local/src/

lighttpd_git_branch="$("${extract_build_style_values_script}" "LIGHTTPD:git-branch" "stripped")"

lighttpd_sourcecode_url="$("${extract_build_style_values_script}" "LIGHTTPD:sourcecode_url" "stripped")"
lighttpd_sha256_url="$("${extract_build_style_values_script}" "LIGHTTPD:sha256_url" "stripped")"
lighttpd_sha512_url="$("${extract_build_style_values_script}" "LIGHTTPD:sha512_url" "stripped")"

if [ "${lighttpd_git_branch}" != "" ]
then
	"${GIT}" config --global advice.detachedHead false
	"${clone_repository_script}" "lighttpd" "${lighttpd_git_branch}" "/usr/local/src" "github" "lighttpd1.4"
elif [ "${lighttpd_sourcecode_url}" != "" ]
then
	"${WGET}" ${lighttpd_sourcecode_url}
	"${WGET}" ${lighttpd_sha256_url}
	"${WGET}" ${lighttpd_sha512_url}

	lighttpd_sourcecode_file="$(${ECHO} ${lighttpd_sourcecode_url} | ${AWK} -F'/' '{print $NF}')"
	lighttpd_sha256_file="$(${ECHO} ${lighttpd_sha256_url} | ${AWK} -F'/' '{print $NF}')"
	lighttpd_sha512_file="$(${ECHO} ${lighttpd_sha512_url} | ${AWK} -F'/' '{print $NF}')"
	verified="no"
	if [ "$(${SHA256SUM} --check /usr/local/src/${lighttpd_sha256_file} | ${GREP} "OK")" != "" ]
	then
		verified="yes"
	fi

	if [ "$(${SHA512SUM} --check /usr/local/src/${lighttpd_sha512_file} | ${GREP} "OK")" != "" ]
	then
		verified="yes"
	fi

	if [ "${verified}" = "no" ]
	then
		exit
	fi

	"${TAR}" -xvzf /usr/local/src/${lighttpd_sourcecode_file} -C /usr/local/src
	"${RM}" /usr/local/src/*tar* /usr/local/src/*sha*
	"${MV}"  /usr/local/src/lighttpd* /usr/local/src/lighttpd1.4

fi

cd lighttpd1.4

"${SED}" -i 's/trap/#trap/g' "${autogen_script}" #was getting a "bad trap error from this script
"${autogen_script}"

lighttpd_modules="$("${extract_build_style_values_script}" "LIGHTTPD:modules-list" "stripped" | ${SED} 's/|.*//g')"

if [ "${lighttpd_modules}" != "" ]
then
	if [ ! -d /etc/lighttpd ]
	then
		"${MKDIR}" /etc/lighttpd
	fi

	"${ECHO}" "server.modules = (" > /etc/lighttpd/modules.conf

	for module in ${lighttpd_modules}
	do
		"${ECHO}" '"'${module}'",' >> /etc/lighttpd/modules.conf
	done

	"${TRUNCATE}" -s -2 /etc/lighttpd/modules.conf
	"${ECHO}" "" >> /etc/lighttpd/modules.conf
	"${ECHO}" ")" >> /etc/lighttpd/modules.conf
fi

#Get any lise of custom mulues that we are installing and compile with the custom modules if there are any or compile a default build if not
static_lighttpd_modules="$("${extract_build_style_values_script}" "LIGHTTPD:static-modules-list" "stripped")"

if [ "${static_lighttpd_modules}" != "" ]
then
	with_modules=""
	for module in ${static_lighttpd_modules}
	do
		with_modules=${with_modules}" --with-${module} "
	done
	./configure -C --prefix=/usr --bindir=/usr/bin --sbindir=/usr/sbin --sysconfdir=/etc --datadir=/usr/share --includedir=/usr/include --libdir=/usr/lib --disable-ipv6  ${with_modules}
else
	./configure -C --prefix=/usr --bindir=/usr/bin --sbindir=/usr/sbin --sysconfdir=/etc --datadir=/usr/share --includedir=/usr/include --libdir=/usr/lib --with-zlib --with-libxml --with-openssl --disable-ipv6
fi

"${MAKE}"
"${MAKE}" install

if [ ! -d  /etc/lighttpd  ]
then
	"${MKDIR}" /etc/lighttpd
fi

if [ ! -d  /var/log/lighttpd  ]
then
	"${MKDIR}" /var/log/lighttpd
fi

"${CHOWN}" www-data:www-data /var/log/lighttpd

#Make lighttpd is avaiable as a service and enable and start it
if [ -f ${HOME}/installation/lighttpd/lighttpd.service ]
then
	"${CP}" ${HOME}/installation/lighttpd/lighttpd.service /lib/systemd/system/lighttpd.service
	"${CHMOD}" 644 /lib/systemd/system/lighttpd.service
fi

"${run_service_command_script}" lighttpd enable
"${run_service_command_script}" lighttpd start

cd ${cwd}

"${TOUCH}" /etc/lighttpd/BUILT_FROM_SOURCE
"${TOUCH}" "${install_lighttpd_script}"
