#!/bin/sh
#: Name:        ConfigureApacheForApplication.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ConfigureApacheForApplication.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureApacheForApplication.sh [options]
#:              ConfigureApacheForApplication.sh [-h|--help]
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
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

if [ ! -d ${HOME}/logs/configure_apache ]
then
	"${MKDIR}" -p ${HOME}/logs/configure_apache
fi

log_file="apache_out_$(${DATE} | ${SED} 's/ //g')"
err_file="apache_err_$(${DATE} | ${SED} 's/ //g')"

"${ECHO}" "Log file is at: ${HOME}/logs/configure_apache/${log_file}"
"${ECHO}" "Error file is at: ${HOME}/logs/configure_apache/${err_file}"

exec 1>>${HOME}/logs/configure_apache/${log_file}
exec 2>>${HOME}/logs/configure_apache/${err_file}

BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
WEBSITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
ROOT_DOMAIN="$(${ECHO} ${WEBSITE_URL} | ${AWK} -F'.' '{$1=""}1' | "${SED}" 's/^.//' | "${SED}" 's/ /\./g')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION' | "${TR}" '[:lower:]' '[:upper:]')"
NO_REVERSE_PROXIES="$("${extract_config_value_script}" 'NOREVERSEPROXIES')"
MOD_SECURITY="$("${extract_config_value_script}" 'MODSECURITY')"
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

if [ -d /etc/apache2/sites-available ] && [ "$(${FIND} /etc/nginx/sites-available -prune -empty 2>/dev/null)" = "" ]
then
	"${RM}" /etc/apache2/sites-available/*
else
	"${MKDIR}" -p /etc/apache2/sites-available
fi

if [ -d /etc/apache2/sites-enabled ] && [ "$(${FIND} /etc/nginx/sites-enabled -prune -empty 2>/dev/null)" = "" ]
then
	"${RM}" /etc/apache2/sites-enabled/*
else
	"${MKDIR}" -p /etc/apache2/sites-enabled
fi

if [ "$("${check_build_style_script}" 'APACHE:source')" = "1" ]
then
	"${SED}" -i 's/#XXXXSOURCE_STYLE####//g' ${HOME}/webserver/configuration/application/apache/apache2.conf
	"${CP}" ${HOME}/webserver/configuration/application/apache/envvars.conf "${ENVVARS}"
else
	"${SED}" -i 's/#XXXXREPO_STYLE####//g' ${HOME}/webserver/configuration/application/apache/apache2.conf
fi

"${SED}" '/#XXXX.*/d' ${HOME}/webserver/configuration/application/apache/apache2.conf
"${CAT}" -s ${HOME}/webserver/configuration/application/apache/apache2.conf > /etc/apache2/apache2.conf

"${OPENSSL}" dhparam -out /etc/ssl/certs/dhparam.pem 2048

export HOME="$(cat /home/homedir.dat)"
"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL}/g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s,XXXXHOMEXXXX,${HOME},g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s/XXXXROOTDOMAINXXXX/${ROOT_DOMAIN}/g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s/XXXXWEBSITE_URLXXXXX/${WEBSERVER_URL}/g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s/XXXXPORTXXXX/${port}/" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s/XXXXPHPVERSIONXXXX/${PHP_VERSION}/" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s;XXXXWEBROOT_DIRECTORYXXXX;${webroot_directory};" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${SED}" -i "s;XXXXWEBROOT_SUBDIRECTORYXXXX;${webroot_subdirectory};" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}

if [ "${MOD_SECURITY}" = "1" ] && [ "${NO_REVERSE_PROXIES}" = "0" ]
then
	"${SED}" -i "s/#XXXXMODSECURITYXXXX//g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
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
	"${SED}" -i "s/#XXXXFASTCGIPORTXXXX//g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
else
	"${SED}" -i "s/#XXXXFASTCGISOCKETXXXX//g" ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
fi

"${SED}" -i '/#XXXX.*/d' ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION}
"${CAT}" -s ${HOME}/webserver/configuration/application/apache/site-available.conf.${APPLICATION} > /etc/apache2/sites-available/${WEBSITE_NAME}
"${CHMOD}" 600 /etc/apache2/sites-available/${WEBSITE_NAME}
"${CHOWN}" root:root /etc/apache2/sites-available/${WEBSITE_NAME}
"${LN}" -s /etc/apache2/sites-available/${WEBSITE_NAME} /etc/apache2/sites-enabled/${WEBSITE_NAME}
"${ECHO}" "/etc/apache2/sites-available/${WEBSITE_NAME}" > ${HOME}/runtime/WEBSERVER_CONFIG_LOCATION.dat

#if ( [ -f ${HOME}/webserver/configuration/application/apache/htaccess/htaccess-${APPLICATION}.conf ] )
#then#
#	if ( [ ! -d ${HOME}/runtime/overridehtaccess ] )
#	then
#		/bin/mkdir -p ${HOME}/runtime/overridehtaccess
#	fi
#	/bin/cp ${HOME}/webserver/configuration/application/apache/htaccess/htaccess-${APPLICATION}.conf ${HOME}/runtime/overridehtaccess/htaccess.conf
#fi

config_settings="$("${extract_build_style_values_script}" "APACHE:settings" "stripped" | ${SED} 's/|.*//g')"

for setting in ${config_settings}
do
	setting_name="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $1}')"
	setting_value="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $2}')"
	"${FIND}" /etc/apache2 -name '*' -type f -exec sed -i "s/^${setting_name}.*/${setting_name} ${setting_value}/" {} +
done

"${CHOWN}" -R www-data:www-data /etc/apache2

for conf_file in /etc/apache2/conf-enabled/sec*
do
	if [ -f "${conf_file}" ]
	then
		"${UNLINK}" ${conf_file}
		break
	fi
done

#MAX_RETRIES=5
#RETRY_COUNT=0

#while ! "${run_service_command_script}" apache2 restart
#do
#    RETRY_COUNT=$((RETRY_COUNT + 1))

 #   if [ "${RETRY_COUNT}" -ge "${MAX_RETRIES}" ]
#	then
#        "${ECHO}" "ERROR: Failed to restart apache2 after ${MAX_RETRIES} attempts."
#        exit 1
#    fi

#    "${ECHO}" "WARNING: Failed to restart apache2. Attempt ${RETRY_COUNT}/${MAX_RETRIES}. Retrying in 5 seconds..."
#    sleep 5
#done

#"${ECHO}" "SUCCESS: apache2 restarted successfully."

#${HOME}/services/dns/TrustRemoteProxy.sh
"${send_email_script}" "THE APACHE WEBSERVER HAS BEEN INSTALLED" "Apache webserver built from repositories is installed and primed" "INFO"
