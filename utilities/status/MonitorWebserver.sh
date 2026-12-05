#!/bin/sh
#: Name:        MonitorWebserver.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (MonitorWebserver.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       MonitorWebserver.sh [options]
#:              MonitorWebserver.sh [-h|--help]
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

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"

######CHANGE THIS token AS YOU DESIRE TO BE SOMETHING YOU CAN DETECT IN YOUR WEBPAGE##########
token="MY token"

while [ 1 ]
do
	"${SLEEP}" 1
	if [ "$(${CURL} "https://${WEBSITE_URL}" | ${GREP} "${token}")" != "" ]
	then
		"${ECHO}" "$(${DATE}):ONLINE" >> ${HOME}/logs/ONLINELOG
	else
		"${ECHO}" "$(${DATE}):OFFLINE" > ${HOME}/logs/ONLINELOG
	fi
done
