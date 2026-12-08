#!/bin/sh
#: Name:        InstallWebserver.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (InstallWebserver.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallWebserver.sh [options]
#:              InstallWebserver.sh [-h|--help]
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
set -x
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
install_nginx_script="${HOME}/installation/InstallNGINX.sh"
configure_nginx_for_application_script="${HOME}/webserver/configuration/ConfigureNginxForApplication.sh"
install_apache_script="${HOME}/installation/InstallApache.sh"
configure_apache_for_application_script="${HOME}/webserver/configuration/ConfigureApacheForApplication.sh"
install_lighttpd_script="${HOME}/installation/InstallLighttpd.sh"
configure_lighttpd_for_application_script="${HOME}/webserver/configuration/ConfigureLighttpdForApplication.sh"
install_webserver_script="${HOME}/runtime/installedsoftware/InstallWebserver.sh"

set -x

WEBSERVER_TYPE="$("${extract_config_value_script}" 'WEBSERVERCHOICE')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
WEBSITE_NAME="$(${ECHO} ${WEBSITE_URL} | ${AWK} -F'.' '{print $2}')"
SERVER_USER="$("${extract_config_value_script}" 'SERVERUSER')"

buildos=""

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

if [ "${WEBSERVER_TYPE}" = "NGINX" ]
then
	"${install_nginx_script}" ${BUILDOS}
	#  while ( [ ! -f ${HOME}/runtime/BESPOKE_APPLICATION_INSTALLED ] )
	#  do
	#          /bin/sleep 1
	#  done
	"${configure_nginx_for_application_script}"
fi

if [ "${WEBSERVER_TYPE}" = "APACHE" ]
then
	"${install_apache_script}" ${BUILDOS}
	#  while ( [ ! -f ${HOME}/runtime/BESPOKE_APPLICATION_INSTALLED ] )
	#  do
	#          /bin/sleep 1
	#  done
	"${configure_apache_for_application_script}"
fi

if [ "${WEBSERVER_TYPE}" = "LIGHTTPD" ]
then
	"${install_lighttpd_script}" ${BUILDOS}
	#  while ( [ ! -f ${HOME}/runtime/BESPOKE_APPLICATION_INSTALLED ] )
	#  do
	#          /bin/sleep 1
	#  done
	"${configure_lighttpd_for_application_script}"

fi

"${TOUCH}" "${install_webserver_script}"
