#!/bin/sh
#: Name:        ConfigureLighttpdForApplication.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ConfigureLighttpdForApplication.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureLighttpdForApplication.sh [options]
#:              ConfigureLighttpdForApplication.sh [-h|--help]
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
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

set -x

if [ ! -d ${HOME}/logs/configure_lighttpd ]
then
	"${MKDIR}" -p ${HOME}/logs/configure_lighttpd
fi

log_file="lighttpd_out_$(${DATE} | ${SED} 's/ //g')"
err_file="lighttpd_err_$(${DATE} | ${SED} 's/ //g')"

"${ECHO}" "Log file is at: ${HOME}/logs/configure_lighttpd/${log_file}"
"${ECHO}" "Error file is at: ${HOME}/logs/configure_lighttpd/${err_file}"

exec 1>>${HOME}/logs/configure_lighttpd/${log_file}
exec 2>>${HOME}/logs/configure_lighttpd/${err_file}

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION' | "${TR}" '[:lower:]' '[:upper:]')"
port="$("${extract_build_style_values_script}" "PHP" "stripped" | ${AWK} -F'|' '{print $2}' | "${SED}" '/^$/d' | "${SED}" 's/ //g')"

#Extract the value of the webroot directory from the application descriptor and if its not set, fall back to a default value
webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
webroot_subdirectory="$(${GREP} "^WEBROOT_SUBDIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"

if [ -f /var/www/html/wr.dat ]
then
	archived_webroot_directory="$(${CAT} /var/www/html/wr.dat)"
fi

if [ "${webroot_directory}" != "${archived_webroot_directory}" ] && [ "${archived_webroot_directory}" != "" ]
then
	webroot_directory="${archived_webroot_directory}"
fi

if [ "${webroot_directory}" = "" ]
then
	webroot_directory="/var/www/html/$(${ECHO} ${APPLICATION} | ${TR} '[:upper:]' '[:lower:]')"
fi

if [ -f /etc/php/${PHP_VERSION}/fpm/php.ini ]
then
	"${SED}" -i "/cgi.fix_pathinfo/c\ cgi.fix_pathinfo=1" /etc/php/${PHP_VERSION}/fpm/php.ini
fi

if [ -f /etc/lighttpd/lighttpd.conf ]
then
	"${RM}" /etc/lighttpd/lighttpd.conf
fi

if [ -f /var/www/html/index.lighttpd.html ]
then
	"${RM}" /var/www/html/index.lighttpd.html
fi

if [ ! -d /var/cache/lighttpd/uploads ]
then
	"${MKDIR}" -p /var/cache/lighttpd/uploads
	"${CHOWN}" -R www-data:www-data /var/cache/lighttpd
fi

if [ ! -d /var/cache/lighttpd/compress ]
then
	"${MKDIR}" -p /var/cache/lighttpd/compress
	"${CHOWN}" www-data:www-data /var/cache/lighttpd/compress
fi

"${SED}" -i "s/XXXXPHPVERSIONXXXX/${PHP_VERSION}/" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
"${SED}" -i "s/XXXXPORTXXXX/${port}/" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL}/g" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
"${SED}" -i "s,XXXXHOMEXXXX,${HOME},g" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
"${SED}" -i "s;XXXXWEBROOT_DIRECTORYXXXX;${webroot_directory};" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
"${SED}" -i "s;XXXXWEBROOT_SUBDIRECTORYXXXX;${webroot_subdirectory};" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}

if [ -f ${HOME}/webserver/configuration/application/lighttpd/mimetypes.conf ]
then
	"${CP}" ${HOME}/webserver/configuration/application/lighttpd/mimetypes.conf /etc/lighttpd/mimetypes.conf
fi

if [ ! -d /var/lib/php/session ]
then
	"${MKDIR}" -p /var/lib/php/sessions
	"${CHOWN}" -R www-data:www-data /var/lib/php
fi

php_ini="/etc/php/${PHP_VERSION}/fpm/php.ini"
www_conf="/etc/php/${PHP_VERSION}/fpm/pool.d/www.conf"
"${SED}" -i "s/^;env/env/g" ${www_conf}

if [ "$(${ECHO} ${port} | ${GREP} -o "^[0-9]*$")" != "" ]
then
	"${SED}" -i "s/^listen =.*/listen = 127.0.0.1:${port}/g" ${www_conf}
	"${SED}" -i "s/^;listen.allowed_clients/listen.allowed_clients/" ${www_conf}
else
	"${SED}" -i "s,^listen =.*,listen = /var/run/php${PHP_VERSION}-fpm.sock,g" ${www_conf}
	"${SED}" -i "s/^;listen.mode/listen.mode/" ${www_conf}
fi

if [ "$(${ECHO} ${port} | ${GREP} -o "^[0-9]*$")" != "" ]
then
	"${SED}" -i "s/#XXXXFASTCGIPORTXXXX//" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
else
	"${SED}" -i "s/#XXXXFASTCGISOCKETXXXX//" ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
fi

"${SED}" -i '/#XXXX.*/d' ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION}
"${CAT}" -s ${HOME}/webserver/configuration/application/lighttpd/lighttpd.conf.${APPLICATION} > /etc/lighttpd/lighttpd.conf
"${CHOWN}" root:root /etc/lighttpd/lighttpd.conf
"${CHMOD}" 600 /etc/lighttpd/lighttpd.conf
"${ECHO}" "/etc/lighttpd/lighttpd.conf" > ${HOME}/runtime/WEBSERVER_CONFIG_LOCATION.dat

config_settings="$("${extract_build_style_values_script}" "LIGHTTPD:settings" "stripped" | ${SED} 's/|.*//g')"
for setting in ${config_settings}
do
	setting_name="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $1}')"
	"${FIND}" /etc/lighttpd -name '*' -type f -exec sed -i "s#.*${setting_name}.*#${setting}#" {} +
done

if [ ! -d /var/cache/lighttpd/uploads ]
then
	"${MKDIR}" -p /var/cache/lighttpd/uploads
	"${CHOWN}" -R www-data:www-data /var/cache/lighttpd
fi

"${send_email_script}" "THE LIGHTTPD WEBSERVER HAS BEEN INSTALLED" "Lighttpd webserver is installed and primed" "INFO"
