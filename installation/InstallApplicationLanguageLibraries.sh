#!/bin/sh
#: Name:        InstallApplicationLanguageLibraries.sh
#: Purpose:     This script will install the php modules needed for the current application type
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallApplicationLanguageLibraries.sh [options]
#:              InstallApplicationLanguageLibraries.sh [-h|--help]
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

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
nala_wrapper_script="${HOME}/installation/nala_wrapper.sh"
aptitude_wrapper_script="${HOME}/installation/aptitude_wrapper.sh"
install_application_language_libraries_script="${HOME}/runtime/installedsoftware/InstallApplicationLanguageLibraries.sh"

if [ "$("${check_config_value_script}" APPLICATIONLANGUAGE:PHP)" = "0" ]
then
	exit
fi

BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
BUILDOS_VERSION="$("${extract_config_value_script}" 'BUILDOSVERSION')"
PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
WEBSERVER_TYPE="$("${extract_config_value_script}" 'WEBSERVERCHOICE')"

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
add_repository_command="${ADD_APT_REPOSITORY} -y "
install_command="${manager} ${options} install "
update_command="${manager} ${options} update "

if [ "${manager}" != "" ]
then
	if [ "${BUILDOS}" = "ubuntu" ]
	then
		if [ "${BUILDOS_VERSION}" = "24.04" ] || [ "${BUILDOS_VERSION}" = "26.04" ]
		then
		#	if ( [ "${BUILDOS_VERSION}" = "24.04" ] && [ "${PHP_VERSION}" = "8.3" ] ) || ( [ "${BUILDOS_VERSION}" = "26.04" ] && [ "${PHP_VERSION}" = "8.5" ] )
	#		then
	#			PHP_VERSION=""
	#		fi

			php_application_modules="$(${GREP} "^PHP_MODULES:" ${HOME}/runtime/application.dat | ${SED} 's/^PHP_MODULES://g' | "${SED}" 's/:/ /g')"

			for module in ${php_application_modules}
			do
				${install_command} php${PHP_VERSION}-${module} ${tail_options}
			done

			application_libraries="$(${GREP} "^REQUIRED_SOFTWARE_LIBRARIES:" ${HOME}/runtime/application.dat | ${SED} 's/^REQUIRED_SOFTWARE_LIBRARIES://g' | "${SED}" 's/:/ /g')"

			for library in ${application_libraries}
			do
				${install_command} ${library} ${tail_options}
			done
		fi
	fi

	if [ "${BUILDOS}" = "debian" ]
	then
	#	if [ "${BUILDOS_VERSION}" = "13" ]
	#	then
#			if [ "${BUILDOS_VERSION}" = "13" ] && [ "${PHP_VERSION}" = "8.4" ]
#			then
#				PHP_VERSION=""
#			fi
#		fi

		php_application_modules="$(${GREP} "^PHP_MODULES:" ${HOME}/runtime/application.dat | ${SED} 's/^PHP_MODULES://g' | "${SED}" 's/:/ /g')"

		for module in ${php_application_modules}
		do
			${install_command} php${PHP_VERSION}-${module} ${tail_options}
		done

		application_libraries="$(${GREP} "^REQUIRED_SOFTWARE_LIBRARIES:" ${HOME}/runtime/application.dat | ${SED} 's/^REQUIRED_SOFTWARE_LIBRARIES://g' | "${SED}" 's/:/ /g')"

		for library in ${application_libraries}
		do
			${install_command} ${library} ${tail_options}
		done
	fi
fi

"${TOUCH}" "${install_application_language_libraries_script}"
