#!/bin/sh
#: Name:        InstallTextBrowser.sh
#: Purpose:     Install our text browser of choice
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallTextBrowser.sh [options]
#:              InstallTextBrowser.sh [-h|--help]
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
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
install_lynx_script="${HOME}/installation/InstallLynx.sh"
install_w3_m_script="${HOME}/installation/InstallW3M.sh"
install_e_links_script="${HOME}/installation/InstallELinks.sh"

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

if [ "$("${check_build_style_script}" 'TEXTBROWSER:lynx')" = "1" ]
then
	"${install_lynx_script}" ${BUILDOS}
fi

if [ "$("${check_build_style_script}" 'TEXTBROWSER:w3m')" = "1" ]
then
	"${install_w3_m_script}" ${BUILDOS}
fi

if [ "$("${check_build_style_script}" 'TEXTBROWSER:elinks')" = "1" ]
then
	"${install_e_links_script}" ${BUILDOS}
fi
