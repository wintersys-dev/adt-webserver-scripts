#!/bin/sh
#: Name:        InstallPHPBase.sh
#: Purpose:     This script will install the php base
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallPHPBase.sh [options]
#:              InstallPHPBase.sh [-h|--help]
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
install_php_base_script="${HOME}/runtime/installedsoftware/InstallPHPBase.sh"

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
nala_update_command=""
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
        nala_update_command="${NALA} update"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "aptitude" ]
then
        manager="${aptitude_wrapper_script}"
        options="-y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold'"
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
                        if ( [ "${BUILDOS_VERSION}" = "24.04" ] && [ "${PHP_VERSION}" = "8.3" ] ) || ( [ "${BUILDOS_VERSION}" = "26.04" ] && [ "${PHP_VERSION}" = "8.5" ] )
                        then
                                PHP_VERSION=""
                                ${install_command} software-properties-common ${tail_options}
                                ${add_repository_command} universe
                                ${update_command}
                                ${install_command} ${tail_options}
                                ${install_command} software-properties-common ${tail_options}
                        else
                                ${install_command} ca-certificates curl ${tail_options}
                                "${CURL}" -fsSLo /usr/share/keyrings/deb.sury.org-php.gpg https://packages.sury.org/php/apt.gpg
                                . /etc/os-release

                                if [ "${BUILDOS_VERSION}" = "24.04" ]
                                then
                                        version_codename="noble"
                                fi
                                if [ "${BUILDOS_VERSION}" = "26.04" ]
                                then
                                        version_codename="resolute"
                                fi

                                case "${version_codename}" in
                                        resolute|noble)
                                                printf '%s\n' \
                                                        'Types: deb' \
                                                        'URIs: https://packages.sury.org/php/' \
                                                        "Suites: ${version_codename}" \
                                                        'Components: main' \
                                                        "Architectures: amd64" \
                                                        'Signed-By: /usr/share/keyrings/deb.sury.org-php.gpg' | "${TEE}" /etc/apt/sources.list.d/php.sources > /dev/null
                                                ;;
                                        *)
                                                printf 'Supported combinations: Ubuntu 26.04 on amd64; Ubuntu 26.04,24.04 on amd64. This host reports %s/%s.\n' "${version_codename}" "amd64" >&2
                                                false
                                                ;;
                                esac

                                ${update_command}
                                ${nala_update_command}
                                "${UPDATE_ALTERNATIVES}" --set php "${PHP}"${PHP_VERSION}
                        fi

                        php_modules="$("${extract_build_style_values_script}" "PHP" "stripped" | ${SED} 's/|.*//g')"

                        for module in ${php_modules}
                        do
                                ${install_command} php${PHP_VERSION}-${module} ${tail_options}
                        done
                fi
        fi

        if [ "${BUILDOS}" = "debian" ]
        then
                if [ "${BUILDOS_VERSION}" = "13" ]
                then
                        ${install_command} lsb-release ca-certificates curl gnupg ${tail_options}
                        ${INSTALL} -d -m 0755 /etc/apt/keyrings
                        ${CURL} -fsSL https://packages.sury.org/php/apt.gpg -o /etc/apt/keyrings/sury-php.gpg
                        ${CHMOD} 0644 /etc/apt/keyrings/sury-php.gpg
                        ${ECHO} "deb [signed-by=/etc/apt/keyrings/sury-php.gpg] https://packages.sury.org/php/ $(. /etc/os-release && /bin/echo "${VERSION_CODENAME}") main" > /etc/apt/sources.list.d/sury-php.list
                        ${update_command}

                        if [ "${PHP_VERSION}" = "8.4" ]
                        then
                                PHP_VERSION=""
                                ${install_command} php ${tail_options}
                        else
                                ${nala_update_command}
                                ${install_command} php${PHP_VERSION} ${tail_options}
                                "${UPDATE_ALTERNATIVES}" --set php "${PHP}"${PHP_VERSION}
                        fi
                fi

                php_modules="$("${extract_build_style_values_script}" "PHP" "stripped" | ${SED} 's/|.*//g')"

                for module in ${php_modules}
                do
                        ${install_command} php${PHP_VERSION}-${module} ${tail_options}
                done

        fi
fi

"${TOUCH}" "${install_php_base_script}"
