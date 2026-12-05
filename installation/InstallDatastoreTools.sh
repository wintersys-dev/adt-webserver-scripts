#!/bin/sh
#: Name:        InstallDatastoreTools.sh
#: Purpose:     This script installs the CLI database client for our database. This
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallDatastoreTools.sh [options]
#:              InstallDatastoreTools.sh [-h|--help]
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
install_i_notify_tools_script="${HOME}/installation/InstallINotifyTools.sh"
install_s3_cmd_script="${HOME}/installation/InstallS3CMD.sh"
install_s5_cmd_script="${HOME}/installation/InstallS5CMD.sh"
install_s3_fs_script="${HOME}/installation/InstallS3FS.sh"
install_r_clone_script="${HOME}/installation/InstallRClone.sh"
install_goofy_fs_script="${HOME}/installation/InstallGoofyFS.sh"
install_geese_fs_script="${HOME}/installation/InstallGeeseFS.sh"

set -x

if [ "${1}" != "" ]
then
	buildos="${1}"
fi

#S3_ACCESS_KEY="$(${HOME}/utilities/config/ExtractConfigValue.sh 'S3ACCESSKEY')"
#no_tokens="$(/bin/echo "${S3_ACCESS_KEY}" | /usr/bin/fgrep -o '|' | /usr/bin/wc -l)"
#no_tokens="$(/usr/bin/expr ${no_tokens} + 1)"

if [ "${buildos}" = "" ]
then
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
else
	BUILDOS="${buildos}"
fi

if [ "$("${check_build_style_script}" 'DATASTORETOOL:s3cmd')" = "1" ]
then
	"${install_i_notify_tools_script}" ${BUILDOS}
	"${install_s3_cmd_script}" ${BUILDOS}
fi

if [ "$("${check_build_style_script}" 'DATASTORETOOL:s5cmd')" = "1" ]
then
	"${install_i_notify_tools_script}" ${BUILDOS}
	"${install_s5_cmd_script}" ${BUILDOS}
fi

if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs')" = "1" ]
then
	"${install_i_notify_tools_script}" ${BUILDOS}
	"${install_s3_fs_script}" ${BUILDOS}
fi

#if ( ( [ "${no_tokens}" -gt "1" ] && [ "$(${HOME}/utilities/config/CheckConfigValue.sh PERSISTASSETSTODATASTORE:1)" = "1" ] ) || ( [ "$(${HOME}/utilities/config/CheckBuildStyle.sh 'DATASTOREMOUNTTOOL:rclone')" = "1" ] ||  [ "$(${HOME}/utilities/config/CheckBuildStyle.sh 'DATASTORETOOL:rclone')" = "1" ] ) )
if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:rclone')" = "1" ] ||  [ "$("${check_build_style_script}" 'DATASTORETOOL:rclone')" = "1" ]
then
	if [ "$("${check_build_style_script}" 'DATASTORETOOL:rclone')" = "1" ]
	then
		"${install_i_notify_tools_script}" ${BUILDOS}
	fi
	"${install_r_clone_script}" ${BUILDOS}
fi

if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof')" = "1" ]
then
	"${install_i_notify_tools_script}" ${BUILDOS}
	"${install_goofy_fs_script}" ${BUILDOS}
fi

if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:geesefs')" = "1" ]
then

	"${install_geese_fs_script}" ${BUILDOS}
fi
