#!/bin/sh
#: Name:        InstallApplicationLanguage.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (InstallApplicationLanguage.sh).
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     2.0
#:
#: Usage:       InstallApplicationLanguage.sh [options]
#:              InstallApplicationLanguage.sh [-h|--help]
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

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
store_config_value_script="${HOME}/utilities/config/StoreConfigValue.sh"
install_application_language_script="${HOME}/runtime/installedsoftware/InstallApplicationLanguage.sh"

if [ "$("${check_config_value_script}" APPLICATIONLANGUAGE:PHP)" = "1" ]
then
	PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION' 2>/dev/null || true)"
	[ -n "${PHP_VERSION}" ] || PHP_VERSION="auto"

	BASE_EXTENSIONS="apcu,xml,gd,intl,zip,mysql,common,pgsql,mbstring,curl,soap"
	APP_MODULES=""
	if [ -r "${HOME}/runtime/application.dat" ]
	then
		APP_MODULES="$("${GREP:-grep}" "^PHP_MODULES:" "${HOME}/runtime/application.dat" 2>/dev/null | "${SED:-sed}" -e 's/^PHP_MODULES://g' -e 's/:/,/g' || true)"
	fi

	ALL_EXTENSIONS="${BASE_EXTENSIONS}"
	[ -n "${APP_MODULES}" ] && ALL_EXTENSIONS="${ALL_EXTENSIONS},${APP_MODULES}"

	"${HOME}/installation/php/InstallPHP.sh" \
		--driver nala \
		--version "${PHP_VERSION}" \
		--extensions "${ALL_EXTENSIONS}" \
		--listen /run/php/php-fpm.sock

    if [ "${PHP_VERSION}" = "auto" ] && [ -x "${store_config_value_script}" ]
    then
    	RESOLVED_PHP_VERSION="$(/usr/bin/php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || true)"
        if [ -n "${RESOLVED_PHP_VERSION}" ]
        then
        	"${store_config_value_script}" "PHPVERSION" "${RESOLVED_PHP_VERSION}" 2>/dev/null 
        fi
	fi
fi


"${MKDIR:-mkdir}" -p "$("${DIRNAME:-dirname}" "${install_application_language_script}")"
"${TOUCH:-touch}" "${install_application_language_script}"

