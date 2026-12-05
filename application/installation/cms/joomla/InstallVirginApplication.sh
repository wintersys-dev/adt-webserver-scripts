#!/bin/sh
#: Name:        InstallVirginApplication.sh
#: Purpose:     This script will download and unpack joomla. The source url for which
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

checksum="0"
if [ "$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${GREP} 'github.com')" != "" ]
then
	SOURCECODE_URL="$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_URL://g' | "${SED}" 's/:/ /g')"
elif [ "$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${GREP} 'joomla.org')" != "" ]
then
	checksum="1"
	SOURCECODE_URL="$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_URL://g' | "${SED}" 's/:/ /g')"
	SOURCECODE_MD5="$(${GREP} "^SOURCECODE_MD5" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_MD5://g' | "${SED}" 's/:/ /g')"
	SOURCECODE_SHA1="$(${GREP} "^SOURCECODE_SHA1" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_SHA1://g' | "${SED}" 's/:/ /g')"
elif [ "$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${GREP} 'joomshaper.com')" != "" ]
then
	SOURCECODE_URL="$(${GREP} "^SOURCECODE_URL" ${HOME}/runtime/application.dat | ${SED} 's/SOURCECODE_URL://g' | "${SED}" 's/:/ /g')"
	archive_type="zip"
	verified_archive_type="zip"
fi

if [ "${archive_type}" = "" ]
then
	if [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.zip$')" != "" ]
	then
		archive_type="zip"
	elif [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.tar.gz$')" != "" ]
	then
		archive_type="tar.gz"
	fi
fi

"${WGET}" -4 https://${SOURCECODE_URL} -O joomla.${archive_type}
"${ECHO}" "${0} $(${DATE}): Downloaded joomla from ${SOURCECODE_URL}"

if [ "${verified_archive_type}" = "" ]
then
	if [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.zip$')" != "" ] && ( [ "${checksum}" = "0" ] || ( [ "$("${MD5SUM}" joomla.zip | "${AWK}" '{print $1}')" = "${SOURCECODE_MD5}" ] || [ "$("${SHA1SUM}" joomla.zip | "${AWK}" '{print $1}')" = "${SOURCECODE_SHA1}" ] ) )
	then
		verified_archive_type="${archive_type}"
	elif [ "$(${ECHO} ${SOURCECODE_URL} | ${GREP} '\.tar.gz$')" != "" ] && ( [ "${checksum}" = "0" ] || ( [ "$("${MD5SUM}" joomla.tar.gz | "${AWK}" '{print $1}')" = "${SOURCECODE_MD5}" ] || [ "$("${SHA1SUM}" joomla.tar.gz | "${AWK}" '{print $1}')" = "${SOURCECODE_SHA1}" ] ) )
	then
		verified_archive_type="${archive_type}"
	fi
fi

webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/joomla"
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
		"${PYTHON3}" -m zipfile -e joomla.${verified_archive_type} ${webroot_directory}
	elif [ "${verified_archive_type}" = "tar.gz" ]
	then
		"${TAR}" xvfz joomla.${verified_archive_type} -C ${webroot_directory}
	fi
	"${RM}" joomla.${verified_archive_type}
	"${CHOWN}" -R www-data:www-data ${webroot_directory}/*
fi

cd ${HOME}
"${ECHO}" "success"
