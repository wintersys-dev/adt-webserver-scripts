#!/bin/sh
#: Name:        InstallVirginApplication.sh
#: Purpose:     This script will download and unpack ossn software. The source url for which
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

set -x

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

ossn_git_branch="$(${GREP} "^OSSN:git-branch:" ${HOME}/runtime/application.dat | ${SED} 's/OSSN:git-branch://g')"

if [ "${ossn_git_branch}" != "" ]
then
	"${RM}" -r /var/www/html/
	"${clone_repository_script}" "opensource-socialnetwork" "${ossn_git_branch}" "${webroot_directory}" "github" "opensource-socialnetwork"
	"${CHOWN}" -R www-data:www-data /var/www/html
else
	checksum="0"
	if [ "$(${GREP} "^SOURCECODE_URL:www.opensource-socialnetwork" ${HOME}/runtime/application.dat | ${GREP} 'opensource-socialnetwork.org')" != "" ]
	then
		SOURCECODE_URL="$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_URL://g' | "${SED}" 's/:/ /g')"
	elif [ "$(${GREP} "^SOURCECODE_URL:github" ${HOME}/runtime/application.dat | ${GREP} 'github.com')" != "" ]
	then
		checksum="1"
		SOURCECODE_URL="$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_URL://g' | "${SED}" 's/:/ /g')"
		SOURCECODE_SHA256="$(${GREP} "^SOURCECODE_SHA256" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_SHA256://g' | "${SED}" 's/:/ /g')"
	fi

	archive_type=""
	if [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.zip$')" != "" ]
	then
		archive_type="zip"
	elif [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.tar.gz$')" != "" ]
	then
		archive_type="tar.gz"
	fi

	"${WGET}" https://${SOURCECODE_URL} -O ossn.${archive_type}
	"${ECHO}" "${0} $(${DATE}): Downloaded ossn from ${SOURCECODE_URL}"

	verified_archive_type=""
	if [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.zip$')" != "" ] && ( [ "${checksum}" = "0"  ] || [ "$("${SHA256SUM}" ossn.zip | "${AWK}" '{print $1}')" = "${SOURCECODE_SHA256}" ] )
	then
		verified_archive_type="${archive_type}"
	elif [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.tar.gz$')" != "" ] && ( [ "${checksum}" = "0"  ] || [ "$("${SHA256SUM}" ossn.tar.gz | "${AWK}" '{print $1}')" = "${SOURCECODE_SHA256}" ] )
	then
		verified_archive_type="${archive_type}"
	fi

	webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

	if [ "${webroot_directory}" = "" ]
	then
		webroot_directory="/var/www/html/ossn"
	fi

	if [ ! -d ${webroot_directory} ]
	then
		"${MKDIR}" -p ${webroot_directory}
		"${CHOWN}" www-data:www-data ${webroot_directory}
		"${CHMOD}" 755 ${webroot_directory}
	fi

	if [ "${verified_archive_type}" != "" ]
	then
		if [ "${verified_archive_type}" = "zip" ]
		then
			"${PYTHON3}" -m zipfile -e ossn.${verified_archive_type} /var/www/html
		elif [ "${verified_archive_type}" = "tar.gz" ]
		then
			"${TAR}" xvfz ossn.${verified_archive_type} -C /var/www/html
		fi
		"${RM}" ossn.${verified_archive_type}
		"${CHOWN}" -R www-data:www-data ${webroot_directory}/*
	fi
fi

cd ${HOME}
"${ECHO}" "success"
