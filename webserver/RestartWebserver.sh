#!/bin/sh
#: Name:        RestartWebserver.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (RestartWebserver.sh).
#: Author:      Peter Winter
#: Date:        29/12/2026
#: Version:     1.1
#:
#: Usage:       RestartWebserver.sh [options]
#:              RestartWebserver.sh [-h|--help]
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

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
install_application_language_script="${HOME}/runtime/installedsoftware/InstallApplicationLanguage.sh"

if [ "$(${HOSTNAME} | ${GREP} "\-auth-")" != "" ]
then
	WEBSITE_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"
else
	WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
fi

# Prevent ourselves even trying to restart if we are not secure
if [ ! -f "${HOME}/ssl/live/${WEBSITE_URL}/fullchain.pem" ] || [ ! -f "${HOME}/ssl/live/${WEBSITE_URL}/privkey.pem" ]
then
	exit 0
fi

WEBSERVER_CHOICE="$("${extract_config_value_script}" 'WEBSERVERCHOICE')"
PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"

if [ "${PHP_VERSION}" = "auto" ] || [ -z "${PHP_VERSION}" ]
then
	RESOLVED_PHP="$(/usr/bin/php -r 'echo PHP_MAJOR_VERSION.".".PHP_MINOR_VERSION;' 2>/dev/null || true)"
	[ -n "${RESOLVED_PHP}" ] && PHP_FPM_SERVICE="php${RESOLVED_PHP}-fpm" || PHP_FPM_SERVICE=""
else
	PHP_FPM_SERVICE="php${PHP_VERSION}-fpm"
fi

restart_php_fpm() {
	if [ -n "${PHP_FPM_SERVICE}" ]
	then
		"${run_service_command_script}" "${PHP_FPM_SERVICE}" stop || true
		"${run_service_command_script}" "${PHP_FPM_SERVICE}" start
	fi
}

if [ "${WEBSERVER_CHOICE}" = "NGINX" ]
then
	restart_php_fpm
	"${run_service_command_script}" "nginx" "stop" || true
	"${run_service_command_script}" "nginx" "start"
fi
if [ "${WEBSERVER_CHOICE}" = "APACHE" ]
then
	restart_php_fpm
	"${run_service_command_script}" "apache2" "stop" || true
	"${run_service_command_script}" "apache2" "start"
fi
if [ "${WEBSERVER_CHOICE}" = "LIGHTTPD" ]
then
	restart_php_fpm
	"${run_service_command_script}" "lighttpd" "stop" || true
	"${run_service_command_script}" "lighttpd" "start"
fi

HOME="$(cat /home/homedir.dat)"

# If PHP is running then we know that PHP must be installed so record this in case we missed it during installation
if [ "$(${PS} -ef | ${GREP} php | ${GREP} -v grep)" != "" ]
then
	"${MKDIR:-mkdir}" -p "$("${DIRNAME:-dirname}" "${install_application_language_script}")"
	"${TOUCH}" "${install_application_language_script}"
fi

