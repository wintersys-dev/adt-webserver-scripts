#!/bin/sh
#: Name:        InstallApplicationLanguage.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (InstallApplicationLanguage.sh).
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     2.1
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

if [ "$("${check_config_value_script}" APPLICATIONLANGUAGE:PHP)" = "1" ] 
then
        LANG_CONF="${HOME}/installation/php/language.conf"
        [ -r "${LANG_CONF}" ] || { "${PRINTF:-printf}" "ERROR: Missing language config: %s\n" "${LANG_CONF}" >&2; exit 1; }

        PHP_VERSION="$(sed -n '/^[[:space:]]*#/!s/.*--version[[:space:]]\{1,\}\([^[:space:]]\{1,\}\).*/\1/p' "${LANG_CONF}" | head -n 1)"

        if [ "${PHP_VERSION}" != "auto" ] && [ -x "${store_config_value_script}" ]
        then
                if [ -n "${PHP_VERSION}" ]
                then
                        "${store_config_value_script}" "PHPVERSION" "${PHP_VERSION}" 2>/dev/null || true
                fi
        fi

        if ! command -v php >/dev/null 2>&1 && [ ! -x /usr/bin/php ]
        then
                INSTALL_CMD="$("${GREP:-grep}" -v '^[[:space:]]*#' "${LANG_CONF}" | "${GREP:-grep}" -v '^[[:space:]]*$' | "${HEAD:-head}" -n 1)"
                [ -n "${INSTALL_CMD}" ] || { "${PRINTF:-printf}" "ERROR: No active command found in %s\n" "${LANG_CONF}" >&2; exit 1; }

                EXPANDED_CMD="$("${PRINTF:-printf}" '%s' "${INSTALL_CMD}" | "${SED:-sed}" "s|\${HOME}|${HOME}|g; s|\$HOME|${HOME}|g")"

                PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION' 2>/dev/null || true)"
                [ -n "${PHP_VERSION}" ] || PHP_VERSION="auto"

             #   BASE_EXTENSIONS="apcu,xml,gd,intl,zip,mysql,common,pgsql,mbstring,curl,soap"
             #   APP_MODULES=""
             #   if [ -r "${HOME}/runtime/application.dat" ]
             #   then
             #           APP_MODULES="$("${GREP:-grep}" "^PHP_MODULES:" "${HOME}/runtime/application.dat" 2>/dev/null | "${SED:-sed}" -e 's/^PHP_MODULES://g' -e 's/:/,/g' || true)"
             #   fi##
#
 #               ALL_EXTENSIONS="${BASE_EXTENSIONS}"
  #              [ -n "${APP_MODULES}" ] && ALL_EXTENSIONS="${ALL_EXTENSIONS},${APP_MODULES}"

               # BASE_EXTENSIONS="xml,gd,intl,zip,mysql,common,pgsql,mbstring,curl,soap"
                APP_MODULES=""
                if [ -r "${HOME}/runtime/application.dat" ]
                then
                        APP_MODULES="$("${GREP:-grep}" "^PHP_MODULES:" "${HOME}/runtime/application.dat" 2>/dev/null | "${SED:-sed}" -e 's/^PHP_MODULES://g' -e 's/:/,/g' || true)"
                fi

                ALL_EXTENSIONS="$("${PRINTF:-printf}" '%s,%s\n' "${BASE_EXTENSIONS}" "${APP_MODULES}" | "${TR:-tr}" ',' '\n' | "${GREP:-grep}" -v '^$' | "${SORT:-sort}" -u | "${PASTE:-paste}" -sd',' -)"

                VERSION_ARG=""
                case " ${EXPANDED_CMD} " in
                        *" --version "*) ;;
                        *) VERSION_ARG="--version ${PHP_VERSION}" ;;
                esac

                # shellcheck disable=SC2086
                ${EXPANDED_CMD} ${VERSION_ARG} --extensions "${ALL_EXTENSIONS}"
        fi

        if [ "${PHP_VERSION}" = "auto" ] && [ -x "${store_config_value_script}" ]
        then
                RESOLVED_PHP_VERSION="$(/usr/bin/php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || true)"
                if [ -n "${RESOLVED_PHP_VERSION}" ]
                then
                        "${store_config_value_script}" "PHPVERSION" "${RESOLVED_PHP_VERSION}" 2>/dev/null || true
                fi
        fi
fi
