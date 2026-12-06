#!/bin/sh
#: Name:        ConfigureNginxForReverseProxy.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ConfigureNginxForReverseProxy.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureNginxForReverseProxy.sh [options]
#:              ConfigureNginxForReverseProxy.sh [-h|--help]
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
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
trust_remote_proxy_script="${HOME}/services/dns/TrustRemoteProxy.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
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

DNS_CHOICE="$("${extract_config_value_script}" 'DNSCHOICE')"
WEBSITE_NAME="$("${extract_config_value_script}" 'WEBSITEDISPLAYNAME')"
WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
AUTHENTICATOR_TYPE="$("${extract_config_value_script}" 'AUTHENTICATORTYPE')"
MOD_SECURITY="$("${extract_config_value_script}" 'MODSECURITY')"
NO_REVERSE_PROXIES="$("${extract_config_value_script}" 'NOREVERSEPROXIES')"
NO_AUTHENTICATORS="$("${extract_config_value_script}" 'NOAUTHENTICATORS')"
AUTH_SERVER_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"
VPC_IP_RANGE="$("${extract_config_value_script}" 'VPCIPRANGE')"
BUILD_MACHINE_IP="$("${extract_config_value_script}" 'BUILDMACHINEIP')"
LOAD_BALANCER="$("${extract_config_value_script}" 'LOADBALANCER')"
SECRET_IDENTIFIER="$("${extract_config_value_script}" 'SECRETIDENTIFIER')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
S3_HOST_BASE="$("${extract_config_value_script}" 'S3HOSTBASE' | "${AWK}" -F'|' '{print $1}')"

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

"${SED}" -i "s/XXXXWEBSITEURLXXXX/${WEBSITE_URL}/g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
"${SED}" -i "s;XXXXHOMEXXXX;${HOME};g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
#/bin/sed -i "s;XXXXVPC_IP_RANGEXXXX;${VPC_IP_RANGE};g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf

if [ "${NO_AUTHENTICATORS}" != "0" ] && [ "${AUTHENTICATOR_TYPE}" = "basic-auth" ] && [ "${NO_REVERSE_PROXIES}" != "0" ]
then
	"${SED}" -i "s/#XXXXBASIC-AUTHXXXX//g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
	"${SED}" -i "s;XXXXBUILD_MACHINE_IPXXXX;${BUILD_MACHINE_IP};g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
	"${TOUCH}" /etc/nginx/.htpasswd

	if [ "${LOAD_BALANCER}" = "1" ]
	then
		#	/bin/sed -i "s;XXXXVPC_IP_RANGEXXXX;127.0.0.1 ${BUILD_MACHINE_IP};g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
		"${SED}" -i "/XXXXVPC_IP_RANGEXXXX/d" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
		"${SED}" -i "s/XXXXAUTH-SERVER-URLXXXX/${AUTH_SERVER_URL}/g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
		"${SED}" -i "s/XXXXBUILD_MACHINE_IPXXXX/${BUILD_MACHINE_IP}/g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
	else
		"${SED}" -i "s;XXXXVPC_IP_RANGEXXXX;${VPC_IP_RANGE};g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
	fi
fi

if [ "${NO_AUTHENTICATORS}" != "0" ] && [ "${AUTHENTICATOR_TYPE}" = "whitelist" ] && [ "${NO_REVERSE_PROXIES}" != "0" ]
then
	if [ ! -d ${HOME}/runtime/authenticator ]
	then
		"${MKDIR}" -p ${HOME}/runtime/authenticator
	fi

	if [ ! -f ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat ]
	then
		"${ECHO}" "Please visit https://${AUTH_SERVER_URL} to gain access" > /var/www/html/e403.html
		"${CHMOD}" 644 /var/www/html/e403.html
		"${CHOWN}" www-data:www-data /var/www/html/e403.html
		"${ECHO}" "error_page 403 /e403.html;
		location = /e403.html
		{
			root   /var/www/html;
			allow all;
			}" > ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
			"${ECHO}" "" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
			"${ECHO}" "allow ${VPC_IP_RANGE};" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
			"${ECHO}" "allow 127.0.0.1;" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
			"${ECHO}" "deny all;" >> ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat
		fi
		"${SED}" -i "s,#XXXXWHITE-LISTXXXX,include ${HOME}/runtime/authenticator/webserver_ip_whitelist.dat;,g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
	else
		"${SED}" -i "s/#XXXXOPEN-PROXYXXXX/            Require all granted/g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
	fi

	if [ "$("${check_build_style_script}" 'NGINX:source')" = "1" ]
	then
		if [ "${MOD_SECURITY}" = "1" ] && [ "${NO_REVERSE_PROXIES}" != "0" ]
		then
			"${SED}" -i "s/#XXXXMODSECURITYXXXX//g" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
		fi
	fi

	if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:2)" = "1" ]
	then
		application_asset_dirs="$(${GREP} "^WEBROOT_ASSET_DIRECTORIES:" ${HOME}/runtime/application.dat | ${SED} 's/WEBROOT_ASSET_DIRECTORIES://g' | "${SED}" 's/:/ /g')"
		count="0"
		for application_assets_directory in ${application_asset_dirs}
		do
			asset_bucket="$(${ECHO} "${WEBSITE_URL}-assets-${application_assets_directory}" | ${SED} -e 's/\./-/g' -e 's;/;-;g' -e 's/--/-/g' -e 's/_/-/g')"
			full_bucket_url="${asset_bucket}.${S3_HOST_BASE}"
			"${CP}" ${HOME}/webserver/configuration/reverseproxy/nginx/redirection-template.conf ${HOME}/runtime/redirection.conf.${count}
			"${SED}" -i "s;XXXXASSETSXXXX;${application_assets_directory};g" ${HOME}/runtime/redirection.conf.${count}
			"${SED}" -i "s/XXXXS3_HOST_URLXXXX/${full_bucket_url}/" ${HOME}/runtime/redirection.conf.${count}
			"${SED}" -i "s/XXXXREFERERXXXX/${WEBSITE_URL}-${SECRET_IDENTIFIER}/g" ${HOME}/runtime/redirection.conf.${count}
			"${SED}" -i -e "/#XXXXS3_REDIRECTIONXXXX/{r ${HOME}/runtime/redirection.conf.${count}" -e 'd}' ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf
			"${RM}" ${HOME}/runtime/redirection.conf.${count}
			count="$((count + 1))"
		done
	fi

	"${SED}" -i "/#XXXX/d" ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf

	"${CAT}" -s ${HOME}/webserver/configuration/reverseproxy/nginx/site-available.conf > /etc/nginx/sites-available/${WEBSITE_NAME}

	if [ -f /etc/nginx/sites-available/${WEBSITE_NAME} ]
	then
		"${CHMOD}" 600 /etc/nginx/sites-available/${WEBSITE_NAME}
		"${CHOWN}" root:root /etc/nginx/sites-available/${WEBSITE_NAME}
	fi

	if [ -f ${HOME}/webserver/configuration/reverseproxy/nginx/nginx.conf ]
	then
		if [ "${DNS_CHOICE}" = "cloudflare" ]
		then
			"${trust_remote_proxy_script}"
			"${SED}" -i "s,#XXXXCLOUDFLAREXXXX,include /etc/nginx/cloudflare;,g" ${HOME}/webserver/configuration/reverseproxy/nginx/nginx.conf
		fi
		"${CAT}" -s ${HOME}/webserver/configuration/reverseproxy/nginx/nginx.conf > /etc/nginx/nginx.conf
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

	if [ -f ${HOME}/webserver/configuration/reverseproxy/nginx/logrotate.conf ]
	then
		"${CP}" ${HOME}/webserver/configuration/reverseproxy/nginx/logrotate.conf /etc/logrotate.d/nginx
	fi

	if [ -d /var/www/html/html ]
	then
		"${RM}" -r /var/www/html/html
	fi

	"${run_service_command_script}" nginx.service restart &
	"${send_email_script}" "THE NGINX WEBSERVER HAS BEEN INSTALLED" "Nginx reverse proxy is installed and primed" "INFO"
