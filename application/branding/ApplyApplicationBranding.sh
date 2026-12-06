#!/bin/sh
#: Name:        ApplyApplicationBranding.sh
#: Purpose:     When you make a baseline of an application, deployment specific values are replaced with generic
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ApplyApplicationBranding.sh [options]
#:              ApplyApplicationBranding.sh [-h|--help]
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
WEBSITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME' | "${SED}" 's/_/ /g')"
WEBSITE_NAME_UPPER="$(${ECHO} ${WEBSITE_NAME} | ${TR} '[:lower:]' '[:upper:]')"
WEBSITE_NAME_LOWER="$(${ECHO} ${WEBSITE_NAME} | ${TR} '[:upper:]' '[:lower:]')"
WEBSITE_NAME_FIRST="$(${ECHO} ${WEBSITE_NAME_LOWER} | ${SED} -e 's/\b\(.\)/\u\1/g')"
domainspecifier="$(${ECHO} ${WEBSITE_URL} | ${AWK} -F'.' '{ for(i = 1; i <= NF; i++) { print $i; } }' | "${CUT}" -c1-3 | "${TR}" '\n' '-' | "${SED}" 's/-//g')"

"${ECHO}" "Applying  application branding. This may take a bit of time...."
"${FIND}" /var/www/html -type f -exec sed -i -e "s/ApplicationDomainSpec/${domainspecifier}/g" -e "s/applicationdomainwww.tld/${WEBSITE_URL}/g" -e "s/applicationrootdomain.tld/${ROOT_DOMAIN}/g" -e "s/The GreatApplication/${WEBSITE_NAME}/g" -e "s/THE GREATAPPLICATION/${WEBSITE_NAME_UPPER}/g" -e "s/GREATAPPLICATION/${WEBSITE_NAME_UPPER}/g" -e  "s/GreatApplication/${WEBSITE_NAME}/g" -e "s/greatapplication/${WEBSITE_NAME_LOWER}/g" -e "s/Greatapplication/${WEBSITE_NAME_FIRST}/g" {} \;
