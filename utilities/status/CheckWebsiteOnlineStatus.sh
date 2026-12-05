#!/bin/sh
#: Name:        CheckWebsiteOnlineStatus.sh
#: Purpose:     This will test of our website is online or not
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       CheckWebsiteOnlineStatus.sh [options]
#:              CheckWebsiteOnlineStatus.sh [-h|--help]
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

check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

website="${1}"

checked="0"
if [ "$("${check_build_style_script}" 'TEXTBROWSER:lynx')" = "1" ]
then
	checked="1"
	"${ECHO}" "FORCE_SSL_PROMPT:YES" > /tmp/cfg.txt
	timeout 23 "${LYNX}" -cfg=/tmp/cfg.txt -dump https://${website} 2>&1 >/dev/null
	status="$?"
	"${RM}" /tmp/cfg.txt
elif [ "$("${check_build_style_script}" 'TEXTBROWSER:w3m')" = "1" ]
then
	checked="1"
	error="$(${YES} | timeout 23 ${W3M} -dump -o ssl_verify_server=0  https://${website} | ${GREP} 'error')"
	"${YES}" | timeout 23 "${W3M}" -dump -o ssl_verify_server=0  https://${website}
	status="$?"
	if [ "${error}" != "" ]
	then
		status="1"
	fi
elif [ "$("${check_build_style_script}" 'TEXTBROWSER:elinks')" = "1" ]
then
	checked="1"
	error="$(${YES} | timeout 23 ${ELINKS} -dump https://${website} | ${GREP} 'error')"
	"${YES}" | timeout 23 "${ELINKS}" -dump https://${website}
	status="$?"
	if [ "${error}" != "" ]
	then
		status="1"
	fi
fi

if [ "${status}" = "0" ] && [ "${checked}" = "1" ]
then
	"${ECHO}" "success"
else
	"${ECHO}" "failure"
fi
