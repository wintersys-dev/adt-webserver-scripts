#!/bin/sh
#: Name:        AddDatastoreRedirection.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (AddDatastoreRedirection.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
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

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
S3_HOST_BASE="$("${extract_config_value_script}" 'S3HOSTBASE')"
application_asset_dirs="$(${GREP} "^WEBROOT_ASSET_DIRECTORIES:" ${HOME}/runtime/application.dat | ${SED} 's/WEBROOT_ASSET_DIRECTORIES://g' | "${SED}" 's/:/ /g')"

"${ECHO}" "RewriteEngine On" > ${HOME}/runtime/redirection.conf

for application_assets_directory in ${application_asset_dirs}
do
	asset_bucket="$(${ECHO} "${WEBSITE_URL}-assets-${application_assets_directory}" | ${SED} -e 's/\./-/g' -e 's;/;-;g' -e 's/--/-/g' -e 's/_/-/g')"
	full_bucket_url="${asset_bucket}.${S3_HOST_BASE}"
	"${CAT}" ${HOME}/webserver/configuration/reverseproxy/apache/redirection-template.conf >> ${HOME}/runtime/redirection.conf
	"${SED}" -i "s/XXXXASSETSXXXX/${application_assets_directory}/" ${HOME}/runtime/redirection.conf
	"${SED}" -i "s/XXXXS3_HOST_URLXXXX/${full_bucket_url}/" ${HOME}/runtime/redirection.conf

	#APACHE
	"${RM}" ${HOME}/runtime/redirection.conf
	"${SED}" -i '/#XXXXS3_REDIRECTIONXXXX/{
	s/#XXXXS3_REDIRECTIONXXXX//g
	r ${HOME}/runtime/redirection.conf
	}' ${HOME}/webserver/configuration/reverseproxy/apache/site-available.conf
done
