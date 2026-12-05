#!/bin/sh
#: Name:        InstallVirginApplication.sh
#: Purpose:     This script will download and unpack moodle. The source url for which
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
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
install_composer_script="${HOME}/installation/InstallComposer.sh"

set -x

if [ ! -d /var/www/outside_webroot/tmp ]
then
	"${MKDIR}" -p /var/www/outside_webroot/tmp
	"${CHOWN}" www-data:www-data /var/www/outside_webroot/tmp
fi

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

moodle_git_branch="$(${GREP} "^MOODLE:git-branch:" ${HOME}/runtime/application.dat | ${SED} 's/MOODLE:git-branch://g')"

if [ "${moodle_git_branch}" != "" ]
then
	"${clone_repository_script}" "moodle" "${moodle_git_branch}" "${webroot_directory}" "github" "moodle"
	"${CHOWN}" -R www-data:www-data /var/www/html

else
	SOURCECODE_URL="$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_URL://g' | "${SED}" 's/:/ /g')"
	SOURCECODE_MD5="$(${GREP} "^SOURCECODE_MD5" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_MD5://g' | "${SED}" 's/:/ /g')"
	SOURCECODE_SHA256="$(${GREP} "^SOURCECODE_SHA256" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_SHA256://g' | "${SED}" 's/:/ /g')"

	"${WGET}" https://${SOURCECODE_URL}
	"${ECHO}" "${0} $(${DATE}): Downloaded moodle from ${SOURCECODE_URL}"

	verified_archive_type=""
	short_archive_name="$(${ECHO} ${SOURCECODE_URL} | ${AWK} -F'/' '{print $NF}')"

	if [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.zip$')" != "" ] && ( [ "$("${MD5SUM}" ${HOME}/runtime/downloads_work_area/${short_archive_name} | "${AWK}" '{print $1}')" = "${SOURCECODE_MD5}" ] || [ "$("${SHA256SUM}" ${HOME}/runtime/downloads_work_area/${short_archive_name} | "${AWK}" '{print $1}')" = "${SOURCECODE_SHA256}" ] )
	then
		verified_archive_type="zip"
	elif [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.tgz$')" != "" ] && ( [ "$("${MD5SUM}" ${HOME}/runtime/downloads_work_area/${short_archive_name} | "${AWK}" '{print $1}')" = "${SOURCECODE_MD5}" ] || [ "$("${SHA256SUM}" ${HOME}/runtime/downloads_work_area/${short_archive_name} | "${AWK}" '{print $1}')" = "${SOURCECODE_SHA256}" ] )
	then
		verified_archive_type="tgz"
	fi

	if [ "${verified_archive_type}" != "" ]
	then
		if [ "${verified_archive_type}" = "zip" ]
		then
			"${PYTHON3}" -m zipfile -e moodle-*.${verified_archive_type} ${HOME}/runtime/downloads_work_area
		elif [ "${verified_archive_type}" = "tgz" ]
		then
			"${TAR}" xvfz moodle-*.${verified_archive_type} -C ${HOME}/runtime/downloads_work_area
		fi
		"${RM}" moodle-*.${verified_archive_type}

		if [ ! -d ${webroot_directory} ]
		then
			"${MKDIR}" -p ${webroot_directory}
		fi

		"${MV}" ${HOME}/runtime/downloads_work_area/moodle/* ${webroot_directory}
		"${CHOWN}" -R www-data:www-data /var/www/html/*
	fi
fi

if [ ! -d ${webroot_directory}/vendor ]
then
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
	"${install_composer_script}" ${BUILDOS}
	if [ ! -d /var/www/outside_webroot ]
	then
		"${MKDIR}" -p /var/www/outside_webroot
		"${CHOWN}" www-data:www-data /var/www/outside_webroot
	fi
	if [ ! -d /var/www/outside_webroot/composer_cache ]
	then
		"${MKDIR}" -p /var/www/outside_webroot/composer_cache
		"${CHOWN}" www-data:www-data /var/www/outside_webroot/composer_cache
	fi
	export COMPOSER_CACHE_DIR="/var/www/outside_webroot/composer_cache"
	cd ${webroot_directory}
	"${SUDO}" -u www-data /usr/local/bin/composer install --no-dev --classmap-authoritative
fi

cd ${HOME}
"${ECHO}" "success"
