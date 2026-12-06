#!/bin/sh
#: Name:        RemoveApplicationBranding.sh
#: Purpose:     When we baseline an appplication we have developed we don't want to be stuck with the
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       RemoveApplicationBranding.sh [options]
#:              RemoveApplicationBranding.sh [-h|--help]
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

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
ROOT_DOMAIN="$(${ECHO} ${WEBSITE_URL} | ${AWK} -F'.' '{$1=""}1' | "${SED}" 's/^ //g' | "${SED}" 's/ /./g')"
WEBSITE_DISPLAY_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME')"
WEBSITE_DISPLAY_NAME_UPPER="$(${ECHO} ${WEBSITE_DISPLAY_NAME} | ${TR} '[:lower:]' '[:upper:]')"
WEBSITE_DISPLAY_NAME_LOWER="$(${ECHO} ${WEBSITE_DISPLAY_NAME} | ${TR} '[:upper:]' '[:lower:]')"
WEBSITE_DISPLAY_NAME_FIRST="$(${ECHO} ${WEBSITE_DISLAY_NAME_LOWER} | ${SED} -e 's/\b\(.\)/\u\1/g')"
domainspecifier="$(${ECHO} ${WEBSITE_URL} | ${AWK} -F'.' '{ for(i = 1; i <= NF; i++) { print $i; } }' | "${CUT}" -c1-3 | "${TR}" '\n' '-' | "${SED}" 's/-//g')"

"${FIND}" . -type f -exec sed -i -e "s/${domainspecifier}/ApplicationDomainSpec/g" -e "s/${WEBSITE_URL}/applicationdomainwww.tld/g" -e "s/${ROOT_DOMAIN}/applicationrootdomain.tld/g" -e "s/${WEBSITE_DISPLAY_NAME}/The GreatApplication/g" -e "s/${WEBSITE_DISPLAY_NAME_UPPER}/THE GREATAPPLICATION/g" -e "s/${WEBSITE_DISPLAY_NAME}/GreatApplication/g" -e "s/${WEBSITE_DISPLAY_NAME_UPPER}/GREATAPPLICATION/g" -e "s/${WEBSITE_DISPLAY_NAME_LOWER}/greatapplication/g" -e "s/${WEBSITE_DISPLAY_NAME_FIRST}/Greatapplication/g" {} \;
