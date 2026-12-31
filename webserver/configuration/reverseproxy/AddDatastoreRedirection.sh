#!/bin/sh
#: Name:        AddDatastoreRedirection.sh
#: Purpose:     Renders S3/object-storage asset redirection rules into
#:              /etc/{apache2,nginx,lighttpd}/snippets/asset-redirects.conf and reloads the proxy.
#: Author:      Peter Winter
#: Date:        31/12/2026
#: Version:     2.0
#:
#: Usage:       AddDatastoreRedirection.sh [options]
#:              AddDatastoreRedirection.sh [-h|--help]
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
set -eu

if [ -r /home/homedir.dat ]
then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]
then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
reload_webserver_script="${HOME}/webserver/ReloadWebserver.sh"

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
S3_HOST_BASE="$("${extract_config_value_script}" 'S3HOSTBASE' | "${AWK:-awk}" -F'|' '{print $1}')"
SECRET_IDENTIFIER="$("${extract_config_value_script}" 'SECRETIDENTIFIER' 2>/dev/null || true)"

application_asset_dirs=""
if [ -r "${HOME}/runtime/application.dat" ]
then
	application_asset_dirs="$("${GREP:-grep}" "^WEBROOT_ASSET_DIRECTORIES:" "${HOME}/runtime/application.dat" 2>/dev/null | "${SED:-sed}" -e 's/^WEBROOT_ASSET_DIRECTORIES://g' -e 's/:/ /g' || true)"
fi

[ -n "${application_asset_dirs}" ] || exit 0

APACHE_REDIRECTS="/etc/apache2/snippets/asset-redirects.conf"
NGINX_REDIRECTS="/etc/nginx/snippets/asset-redirects.conf"
LIGHTTPD_REDIRECTS="/etc/lighttpd/snippets/asset-redirects.conf"

[ -d /etc/apache2/snippets ] && "${PRINTF:-printf}" 'RewriteEngine On\n' > "${APACHE_REDIRECTS}"
[ -d /etc/nginx/snippets ] && : > "${NGINX_REDIRECTS}"
[ -d /etc/lighttpd/snippets ] && : > "${LIGHTTPD_REDIRECTS}"

for application_assets_directory in ${application_asset_dirs}
do
	clean_dir="$("${PRINTF:-printf}" '%s' "${application_assets_directory}" | "${SED:-sed}" -e 's|^/*||' -e 's|/*$||')"
	[ -n "${clean_dir}" ] || continue

	asset_bucket="$("${PRINTF:-printf}" '%s-assets-%s' "${WEBSITE_URL}" "${clean_dir}" | "${SED:-sed}" -e 's/\./-/g' -e 's;/;-;g' -e 's/--/-/g' -e 's/_/-/g')"
	full_bucket_url="${asset_bucket}.${S3_HOST_BASE}"

	if [ -f "${APACHE_REDIRECTS}" ]
	then
		"${CAT:-cat}" >> "${APACHE_REDIRECTS}" <<EOF
RewriteCond %{HTTP_REFERER} !^https?://(${WEBSITE_URL}|${WEBSITE_URL}-${SECRET_IDENTIFIER}) [NC]
RewriteRule ^/${clean_dir}/(.*)$ https://${full_bucket_url}/\$1 [R=302,L]
EOF
	fi

	if [ -f "${NGINX_REDIRECTS}" ]
	then
		"${CAT:-cat}" >> "${NGINX_REDIRECTS}" <<EOF
location ^~ /${clean_dir}/ {
    return 302 https://${full_bucket_url}\$request_uri;
}
EOF
	fi

	if [ -f "${LIGHTTPD_REDIRECTS}" ]
	then
		"${CAT:-cat}" >> "${LIGHTTPD_REDIRECTS}" <<EOF
\$HTTP["url"] =~ "^/${clean_dir}/(.*)\$" {
    url.redirect = ( "^/${clean_dir}/(.*)\$" => "https://${full_bucket_url}/\$1" )
}
EOF
	fi
done

[ -x "${reload_webserver_script}" ] && "${reload_webserver_script}"

