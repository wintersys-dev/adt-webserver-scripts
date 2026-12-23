#!/bin/sh
#: Name:        InstallOptionalSoftware.sh
#: Purpose:     This will install all software on the database. If you add new software that
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallOptionalSoftware.sh [options]
#:              InstallOptionalSoftware.sh [-h|--help]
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

if [ ! -d ${HOME}/installation/logs ]
then
        "${MKDIR}" ${HOME}/installation/logs
fi

check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
nala_wrapper="${HOME}/installation/nala_wrapper.sh"

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"

if [ "`/usr/bin/hostname | /bin/grep "^ws-"`" != "" ]
then
	${HOME}/application/InstallApplication.sh &
	if [ "$("${check_build_style_script}" 'PHP:')" = "1" ]
	then
		#${HOME}/installation/InstallPHPBase.sh
		#${HOME}/installation/InstallApplicationLanguage.sh
		${HOME}/installation/InstallPHP.sh --manifest ${HOME}/installation/manifests/default.manifest --version ${PHP_VERSION} --extensions apcu,xml,gd,intl,zip,mysql,common,pgsql,mbstring,curl,soap,imagick
		if [ "$(${HOME}/utilities/processing/RunServiceCommand.sh php${PHP_VERSION}-fpm status | /bin/grep 'active (running)')" != "" ]
		then
			/bin/touch ${HOME}/runtime/installedsoftware/InstallApplicationLanguage.sh
		fi
		#${HOME}/installation/InstallApplicationLanguageLibraries.sh
		#${HOME}/application/configuration/ConfigureApplicationLanguageSettings.sh
	fi
	${HOME}/installation/InstallWebserver.sh
elif [ "`/usr/bin/hostname | /bin/grep "^rp-"`" != "" ]
then
	${HOME}/installation/InstallReverseProxy.sh
elif [ "`/usr/bin/hostname | /bin/grep "\-auth-"`" != "" ]
then
	if [ "$("${check_build_style_script}" 'PHP:')" = "1" ]
	then
		#${HOME}/installation/InstallPHPBase.sh
		#${HOME}/installation/InstallApplicationLanguage.sh
		#${HOME}/installation/InstallApplicationLanguageLibraries.sh
		#${HOME}/application/configuration/ConfigureApplicationLanguageSettings.sh
		${HOME}/installation/InstallPHP.sh --manifest ${HOME}/installation/manifests/default.manifest --version ${PHP_VERSION} --extensions apcu,xml,gd,intl,zip,mysql,common,pgsql,mbstring,curl,soap,imagick
		
		if [ "$(${HOME}/utilities/processing/RunServiceCommand.sh php${PHP_VERSION}-fpm status | /bin/grep 'active (running)')" != "" ]
		then
			/bin/touch ${HOME}/runtime/installedsoftware/InstallApplicationLanguage.sh
		fi
	fi
	${HOME}/installation/InstallAuthenticator.sh
fi

#${HOME}/installation/InstallDatabaseClient.sh
${HOME}/installation/InstallApplicationTooling.sh
${HOME}/installation/InstallDatastoreMountTools.sh

${HOME}/installation/InstallFuse3.sh


if [ "$("${check_build_style_script}" 'FAIL2BAN:active')" = "1" ]
then
  ${HOME}/installation/InstallFail2Ban.sh
fi

if [ "$("${check_build_style_script}" 'EMAILUTIL:sendemail')" = "1" ]
then
        "${nala_wrapper}" install -y --no-install-recommends sendemail libnet-ssleay-perl libio-socket-ssl-perl
elif [ "$("${check_build_style_script}" 'EMAILUTIL:ssmtp')" = "1" ]
then
        "${nala_wrapper}" install -y --no-install-recommends msmtp msmtp-mta mailutils
fi

