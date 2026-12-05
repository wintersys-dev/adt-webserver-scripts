#!/bin/sh
#: Name:        InstallVirginApplication.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (InstallVirginApplication.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallVirginApplication.sh [options]
#:              InstallVirginApplication.sh [-h|--help]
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

clone_repository_script="${HOME}/services/git/CloneRepository.sh"

if [ ! -d ${HOME}/runtime/downloads_work_area ]
then
	"${MKDIR}" -p ${HOME}/runtime/downloads_work_area
fi

"${RM}" -r ${HOME}/runtime/downloads_work_area/*

cd ${HOME}/runtime/downloads_work_area

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/moodle"
fi

social_messenger_git_branch="$(${GREP} "^SOCIAL-MESSENGER:git-branch:" ${HOME}/runtime/application.dat | ${SED} 's/SOCIAL-MESSENGER:git-branch://g')"
"${RM}" -r /var/www/html/

"${clone_repository_script}" "php-social-messenger" "${social_messenger_git_branch}" "${webroot_directory}" "github" "php-social-messenger"
"${CHOWN}" -R www-data:www-data /var/www/html
