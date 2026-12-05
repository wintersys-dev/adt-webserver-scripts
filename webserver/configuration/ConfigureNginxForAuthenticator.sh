#!/bin/sh
#: Name:        ConfigureNginxForAuthenticator.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ConfigureNginxForAuthenticator.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureNginxForAuthenticator.sh [options]
#:              ConfigureNginxForAuthenticator.sh [-h|--help]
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

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
trust_remote_proxy_script="${HOME}/services/dns/TrustRemoteProxy.sh"
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

if [ ! -d ${HOME}/logs/configure_nginx ]
then
	"${MKDIR}" -p ${HOME}/logs/configure_nginx
fi

log_file="nginx_out_$(${DATE} | ${SED} 's/ //g')"
err_file="nginx_err_$(${DATE} | ${SED} 's/ //g')"

"${ECHO}" "Log file is at: ${HOME}/logs/configure_nginx/${log_file}"
"${ECHO}" "Error file is at: ${HOME}/logs/configure_nginx/${err_file}"

exec 1>>${HOME}/logs/configure_nginx/${log_file}
exec 2>>${HOME}/logs/configure_nginx/${err_file}

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

DNS_CHOICE="$("${extract_config_value_script}" 'DNSCHOICE')"
PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
WEBSITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
WEBSITE_URL="$(${ECHO} ${WEBSITE_URL} | ${SED} 's/[^.]*./auth./')"
USER_EMAIL_DOMAIN="$("${extract_config_value_script}" 'USEREMAILDOMAIN')"
MOD_SECURITY="$("${extract_config_value_script}" 'MODSECURITY')"
AUTHENTICATOR_TYPE="$("${extract_config_value_script}" 'AUTHENTICATORTYPE')"
port="$("${extract_build_style_values_script}" "PHP" "stripped" | ${AWK} -F'|' '{print $2}' | "${SED}" '/^$/d'  | "${SED}" 's/ //g')"

if [ -d /etc/nginx/sites-available ] && [ "$(${FIND} /etc/nginx/sites-available -prune -empty 2>/dev/null)" = "" ]
then
	"${RM}" /etc/nginx/sites-available/*
else
	"${MKDIR}" -p /etc/nginx/sites-available
fi

if [ -f /etc/nginx/fastcgi.conf ]
then
	"${CP}" /etc/nginx/fastcgi.conf /etc/nginx/fastcgi_params
fi

if [ -d /etc/nginx/sites-enabled ] && [ "$(${FIND} /etc/nginx/sites-enabled -prune -empty 2>/dev/null)" = "" ]
then
	"${RM}" /etc/nginx/sites-enabled/*
else
	"${MKDIR}" -p /etc/nginx/sites-enabled
fi

"${OPENSSL}" dhparam -dsaparam -out /etc/ssl/certs/dhparam.pem 4096

"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL}/g" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
"${SED}" -i "s;XXXXHOMEXXXX;${HOME};g" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
"${SED}" -i "s/XXXXPHPVERSIONXXXX/${PHP_VERSION}/" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
"${SED}" -i "s/XXXXPORTXXXX/${port}/" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
"${SED}" -i "s/XXXXBUILD_MACHINE_IPXXXX/${BUILD_MACHINE_IP}/g" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf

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

"${SED}" -i "s%^open_basedir =.*%open_basedir = /var/www%" ${php_ini}

if [ "$(${ECHO} ${port} | ${GREP} -o "^[0-9]*$")" != "" ]
then
	"${SED}" -i "s/#XXXXPHPPORTXXXX//g" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
else
	"${SED}" -i "s/#XXXXPHPSOCKETXXXX//g" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
fi

if [ "$("${check_build_style_script}" 'NGINX:source')" = "1" ]
then
	if [ "${MOD_SECURITY}" = "1" ]
	then
		"${SED}" -i "s/#XXXXMODSECURITYXXXX//g" ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf
	fi
fi

"${CAT}" -s ${HOME}/webserver/configuration/authenticator/nginx/site-available.conf > /etc/nginx/sites-available/${WEBSITE_NAME}

if [ -f /etc/nginx/sites-available/${WEBSITE_NAME} ]
then
	"${CHMOD}" 600 /etc/nginx/sites-available/${WEBSITE_NAME}
	"${CHOWN}" root:root /etc/nginx/sites-available/${WEBSITE_NAME}
fi

if [ -f ${HOME}/webserver/configuration/authenticator/nginx/nginx.conf ]
then
	if [ "${DNS_CHOICE}" = "cloudflare" ]
	then
		"${trust_remote_proxy_script}"
		"${SED}" -i "s,#XXXXCLOUDFLAREXXXX,include /etc/nginx/cloudflare;,g" ${HOME}/webserver/configuration/authenticator/nginx/nginx.conf
	fi
	"${CAT}" -s ${HOME}/webserver/configuration/authenticator/nginx/nginx.conf > /etc/nginx/nginx.conf
	"${CHMOD}" 600  /etc/nginx/nginx.conf
	"${CHOWN}" root:root  /etc/nginx/nginx.conf
fi

if [ -f /etc/nginx/sites-available/${WEBSITE_NAME} ]
then
	"${LN}" -s /etc/nginx/sites-available/${WEBSITE_NAME} /etc/nginx/sites-enabled/${WEBSITE_NAME}
fi

"${ECHO}" "/etc/nginx/sites-available/${WEBSITE_NAME}" > ${HOME}/runtime/WEBSERVER_CONFIG_LOCATION.dat

config_settings="$("${extract_build_style_values_script}" "NGINX:settings" "stripped" | ${SED} 's/|.*//g')"

for setting in ${config_settings}
do
	setting_name="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $1}')"
	setting_value="$(${ECHO} ${setting} | ${AWK} -F'=' '{print $2}')"
	"${FIND}" /etc/nginx -name '*' -type f -exec sed -i "s/${setting_name}.*/${setting_name} ${setting_value};/" {} +
done

if [ -f ${HOME}/webserver/configuration/authenticator/nginx/logrotate.conf ]
then
	"${CP}" ${HOME}/webserver/configuration/authenticator/nginx/logrotate.conf /etc/logrotate.d/nginx
fi

if [ "${AUTHENTICATOR_TYPE}" = "firewall" ] || [ "${AUTHENTICATOR_TYPE}" = "whitelist" ]
then
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/index.html /var/www/html/index.html
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/submit.php /var/www/html/submit.php
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/submit1.php /var/www/html/submit1.php
	"${CHOWN}" www-data:www-data /var/www/html/*
	"${CHMOD}" 644 /var/www/html/*
	"${SED}" -i "s/XXXXUSEREMAILDOMAINXXXX/${USER_EMAIL_DOMAIN}/g" /var/www/html/index.html
	"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL}/g" /var/www/html/index.html
	if [ ! -d /var/www/${AUTHENTICATOR_TYPE} ]
	then
		"${MKDIR}" /var/www/${AUTHENTICATOR_TYPE}
		"${CHOWN}" www-data:www-data /var/www/${AUTHENTICATOR_TYPE}
	fi
elif [ "${AUTHENTICATOR_TYPE}" = "basic-auth" ]
then
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/index.html /var/www/html/index.html
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/submit.php /var/www/html/submit.php
	"${CHOWN}" www-data:www-data /var/www/html/*
	"${CHMOD}" 644 /var/www/html/*
	"${SED}" -i "s/XXXXUSEREMAILDOMAINXXXX/${USER_EMAIL_DOMAIN}/g" /var/www/html/index.html
	if [ ! -d /var/www/${AUTHENTICATOR_TYPE} ]
	then
		"${MKDIR}" /var/www/${AUTHENTICATOR_TYPE}
		"${CHOWN}" www-data:www-data /var/www/${AUTHENTICATOR_TYPE}
	fi
elif [ "${AUTHENTICATOR_TYPE}" = "wire-guard" ]
then
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/index.html /var/www/html/index.html
	"${CP}" ${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/submit.php /var/www/html/submit.php
	"${CHOWN}" www-data:www-data /var/www/html/*
	"${CHMOD}" 644 /var/www/html/*
	"${SED}" -i "s/XXXXUSEREMAILDOMAINXXXX/${USER_EMAIL_DOMAIN}/g" /var/www/html/index.html
	"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL}/g" /var/www/html/index.html
	reverseproxy_ips="$("${list_from_datastore_script}" "config" "reverseproxyips/*")"
	"${SED}" -i "s/XXXXREVERSE_PROXY_IPSXXXX/${reverseproxy_ips}/g" /var/www/html/index.html

	if [ ! -d /var/www/${AUTHENTICATOR_TYPE} ]
	then
		"${MKDIR}" /var/www/${AUTHENTICATOR_TYPE}
		"${CHOWN}" www-data:www-data /var/www/${AUTHENTICATOR_TYPE}
	fi
fi

"${SED}" -i "/#XXXX/d" /etc/nginx/sites-available/${WEBSITE_NAME}

if [ -d /var/www/html/html ]
then
	"${RM}" -r /var/www/html/html
fi

"${run_service_command_script}" php${PHP_VERSION}-fpm stop
"${run_service_command_script}" php${PHP_VERSION}-fpm start
"${run_service_command_script}" nginx stop
"${run_service_command_script}" nginx start

"${send_email_script}" "THE NGINX WEBSERVER HAS BEEN INSTALLED" "Nginx authenticator is installed and primed" "INFO"
