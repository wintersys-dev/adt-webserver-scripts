#!/bin/sh
#: Name:        InstallAuthenticator.sh
#: Purpose:     This script will install the chosen webserver configured as an authenticator
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallAuthenticator.sh [options]
#:              InstallAuthenticator.sh [-h|--help]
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
install_apache_script="${HOME}/installation/InstallApache.sh"
configure_apache_for_authenticator_script="${HOME}/webserver/configuration/ConfigureApacheForAuthenticator.sh"
install_nginx_script="${HOME}/installation/InstallNGINX.sh"
configure_nginx_for_authenticator_script="${HOME}/webserver/configuration/ConfigureNginxForAuthenticator.sh"
install_lighttpd_script="${HOME}/installation/InstallLighttpd.sh"
configure_lighttpd_for_authenticator_script="${HOME}/webserver/configuration/ConfigureLighttpdForAuthenticator.sh"
#install_authenticator_script="${HOME}/runtime/installedsoftware/InstallAuthenticator.sh"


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

if [ "$("${check_config_value_script}" WEBSERVERCHOICE:APACHE)" = "1" ]
then
	"${install_apache_script}" ${BUILDOS}
	"${configure_apache_for_authenticator_script}"
fi

if [ "$("${check_config_value_script}" WEBSERVERCHOICE:NGINX)" = "1" ]
then
	"${install_nginx_script}" ${BUILDOS}
	"${configure_nginx_for_authenticator_script}"
fi

if [ "$("${check_config_value_script}" WEBSERVERCHOICE:LIGHTTPD)" = "1" ]
then
	"${install_lighttpd_script}" ${BUILDOS}
	"${configure_lighttpd_for_authenticator_script}"
fi

#"${TOUCH}" "${install_authenticator_script}"
