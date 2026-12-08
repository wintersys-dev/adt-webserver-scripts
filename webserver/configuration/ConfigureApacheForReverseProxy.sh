#!/bin/sh
#: Name:        ConfigureApacheForReverseProxy.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ConfigureApacheForReverseProxy.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureApacheForReverseProxy.sh [options]
#:              ConfigureApacheForReverseProxy.sh [-h|--help]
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

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"

set -x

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
MOD_SECURITY="$("${extract_config_value_script}" 'MODSECURITY')"
NO_REVERSE_PROXIES="$("${extract_config_value_script}" 'NOREVERSEPROXIES')"
SERVER_USER="$("${extract_config_value_script}" 'SERVERUSER')"
NO_AUTHENTICATORS="$("${extract_config_value_script}" 'NOAUTHENTICATORS')"
AUTHENTICATOR_TYPE="$("${extract_config_value_script}" 'AUTHENTICATORTYPE')"
AUTH_SERVER_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
VPC_IP_RANGE="$("${extract_config_value_script}" 'VPCIPRANGE')"
LOADBALANCER="$("${extract_config_value_script}" 'LOADBALANCER')"
BUILD_MACHINE_IP="$("${extract_config_value_script}" 'BUILDMACHINEIP')"
SECRET_IDENTIFIER="$("${extract_config_value_script}" 'SECRETIDENTIFIER')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
S3_HOST_BASE="$("${extract_config_value_script}" 'S3HOSTBASE' | "${AWK}" -F'|' '{print $1}')"

port="$("${extract_build_style_values_script}" "PHP" "stripped" | ${AWK} -F'|' '{print $2}' | "${SED}" '/^$/d' | "${SED}" 's/ //g')"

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
	"${SED}" -i 's/#XXXXSOURCE_STYLE####//g' ${HOME}/webserver/configuration/reverseproxy/apache/apache2.conf
	"${CP}" ${HOME}/webserver/configuration/reverseproxy/apache/envvars.conf "${ENVVARS}"
else
	"${SED}" -i 's/#XXXXREPO_STYLE####//g' ${HOME}/webserver/configuration/reverseproxy/apache/apache2.conf
fi

"${SED}" '/#XXXX.*/d' ${HOME}/webserver/configuration/reverseproxy/apache/apache2.conf
"${CAT}" -s ${HOME}/webserver/configuration/reverseproxy/apache/apache2.conf > /etc/apache2/apache2.conf

"${OPENSSL}" dhparam -out /etc/ssl/certs/dhparam.pem 2048

export HOME="$(cat /home/homedir.dat)"
"${SED}" -i "s,XXXXHOMEXXXX,${HOME},g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${SED}" -i "s/XXXXROOTDOMAINXXXX/${ROOT_DOMAIN}/g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${SED}" -i "s/XXXXBUILD_MACHINE_IPXXXX/${BUILD_MACHINE_IP}/g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${SED}" -i "s/XXXXPORTXXXX/${port}/" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${SED}" -i "s/XXXXPHPVERSIONXXXX/${PHP_VERSION}/" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${SED}" -i "s/#XXXXPROXYXXXX//g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${SED}" -i "s/XXXXWEBSITE_URLXXXX/${WEBSITE_URL}/g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf

if [ "${NO_AUTHENTICATORS}" != "0" ] && [ "${AUTHENTICATOR_TYPE}" = "basic-auth" ] && [ "${NO_REVERSE_PROXIES}" != "0" ]
then
	"${SED}" -i "s/#XXXXBASIC-AUTHXXXX//g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
	"${SED}" -i "/#XXXXBASIC-AUTH1XXXX/d" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
	"${SED}" -i "s/XXXXAUTH-SERVER-URLXXXX/${AUTH_SERVER_URL}/g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
	"${SED}" -i "s/Require all granted/#Require all granted/g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf

	if [ "${LOADBALANCER}" = "1" ]
	then
		"${SED}" -i "s;XXXXVPC_IP_RANGEXXXX;127.0.0.1 ${BUILD_MACHINE_IP};g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
	else
		"${SED}" -i "s;XXXXVPC_IP_RANGEXXXX;127.0.0.1 ${VPC_IP_RANGE};g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
	fi

	"${TOUCH}" /etc/apache2/.htpasswd
fi

if [ "${NO_AUTHENTICATORS}" != "0" ] && [ "${AUTHENTICATOR_TYPE}" = "whitelist" ] && [ "${NO_REVERSE_PROXIES}" != "0" ]
then
	if [ ! -d ${HOME}/runtime/authenticator ]
	then
		"${MKDIR}" -p ${HOME}/runtime/authenticator
	fi

	if [ ! -f ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat ]
	then
		"${ECHO}" "ErrorDocument 403 'Please visit https://"${AUTH_SERVER_URL}" to gain access'" > ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		"${ECHO}" "" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		"${ECHO}" "Require ip ${VPC_IP_RANGE}" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		"${ECHO}" "Require ip 127.0.0.1" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
	fi
	"${SED}" -i "s;#XXXXWHITE-LISTXXXX;IncludeOptional ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat;g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
	"${SED}" -i "s/#XXXXBASIC-AUTH1XXXX//g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
else
	"${SED}" -i "s/#XXXXOPEN-PROXYXXXX/            Require all granted/g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
fi

if [ "${MOD_SECURITY}" = "1" ] && [ "${NO_REVERSE_PROXIES}" = "0" ]
then
	"${SED}" -i "s/#XXXXMODSECURITYXXXX//g" ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
fi

if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:2)" = "1" ]
then
	application_asset_dirs="$(${GREP} "^WEBROOT_ASSET_DIRECTORIES:" ${HOME}/runtime/application.dat | ${SED} 's/WEBROOT_ASSET_DIRECTORIES://g' | "${SED}" 's/:/ /g')"

	count="1"
	for application_assets_directory in ${application_asset_dirs}
	do
		asset_bucket="$(${ECHO} "${WEBSITE_URL}-assets-${application_assets_directory}" | ${SED} -e 's/\./-/g' -e 's;/;-;g' -e 's/--/-/g' -e 's/_/-/g')"
		full_bucket_url="${asset_bucket}.${S3_HOST_BASE}"
		"${CP}" ${HOME}/webserver/configuration/reverseproxy/apache/redirection-template.conf ${HOME}/runtime/redirection.conf.${count}
		"${SED}" -i "s;XXXXASSETSXXXX;${application_assets_directory};g" ${HOME}/runtime/redirection.conf.${count}
		"${SED}" -i "s/XXXXS3_HOST_URLXXXX/${full_bucket_url}/" ${HOME}/runtime/redirection.conf.${count}
		"${SED}" -i "s/XXXXREFERERXXXX/${WEBSITE_URL}-${SECRET_IDENTIFIER}/g" ${HOME}/runtime/redirection.conf.${count}
		"${SED}" -i -e "/#XXXXS3_REDIRECTIONXXXX/{r ${HOME}/runtime/redirection.conf.${count}" -e 'd}' ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
		"${RM}" ${HOME}/runtime/redirection.conf.${count}
		count="$((count + 1))"
	done
fi

"${SED}" -i '/#XXXX.*/d' ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
"${CAT}" -s ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf > /etc/apache2/sites-available/${WEBSITE_NAME}
"${CHMOD}" 600 /etc/apache2/sites-available/${WEBSITE_NAME}
"${CHOWN}" root:root /etc/apache2/sites-available/${WEBSITE_NAME}
"${LN}" -s /etc/apache2/sites-available/${WEBSITE_NAME} /etc/apache2/sites-enabled/${WEBSITE_NAME}
"${ECHO}" "/etc/apache2/sites-available/${WEBSITE_NAME}" > ${HOME}/runtime/WEBSERVER_CONFIG_LOCATION.dat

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
#    RETRY_COUNT=$((RETRY_COUNT + 1))#
#
 #   if [ "${RETRY_COUNT}" -ge "${MAX_RETRIES}" ]
	#then
     #   "${ECHO}" "ERROR: Failed to restart apache2 after ${MAX_RETRIES} attempts."
     #   exit 1
   # fi

   # "${ECHO}" "WARNING: Failed to restart apache2. Attempt ${RETRY_COUNT}/${MAX_RETRIES}. Retrying in 5 seconds..."
   # sleep 5
#done

#"${ECHO}" "SUCCESS: apache2 restarted successfully."

#${HOME}/services/dns/TrustRemoteProxy.sh
"${send_email_script}" "THE APACHE WEBSERVER HAS BEEN INSTALLED" "Apache webserver built from repositories is installed and primed" "INFO"
