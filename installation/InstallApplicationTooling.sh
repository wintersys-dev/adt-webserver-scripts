#!/bin/sh
#: Name:        InstallApplicationTooling.sh
#: Purpose:     This script installs the application specific toolling
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallApplicationTooling.sh [options]
#:              InstallApplicationTooling.sh [-h|--help]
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
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
install_wpcli_script="${HOME}/installation/InstallWPCLI.sh"
install_composer_script="${HOME}/installation/InstallComposer.sh"
install_drush_script="${HOME}/installation/InstallDrush.sh"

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

pre_or_post="${2}"

if [ "$("${check_config_value_script}" APPLICATION:joomla)" = "1" ]
then
	:
fi

if [ "$("${check_config_value_script}" APPLICATION:wordpress)" = "1" ] && [ "${pre_or_post}" = "pre" ]
then
	if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" != "1" ]
	then
		"${install_wpcli_script}" ${BUILDOS}
	fi
fi

if [ "$("${check_config_value_script}" APPLICATION:drupal)" = "1" ] && [ "${pre_or_post}" = "post" ]
then
	if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" != "1" ]
	then
		"${install_composer_script}" ${BUILDOS}
		"${install_drush_script}" ${BUILDOS}
	fi
fi

if [ "$("${check_config_value_script}" APPLICATION:moodle)" = "1" ]
then
	:
fi
