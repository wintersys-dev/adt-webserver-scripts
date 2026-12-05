#!/bin/sh
#: Name:        ApplyAssetsRedirectionPolicy.sh
#: Purpose:     This script mounts a bucket from a cloud based datastore and uses it
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ApplyAssetsRedirectionPolicy.sh [options]
#:              ApplyAssetsRedirectionPolicy.sh [-h|--help]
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

install_s3_cmd_script="${HOME}/installation/InstallS3CMD.sh"
initialise_datastore_settings_assets_script="${HOME}/services/datastore/InitialiseDatastoreSettingsAssets.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"

if [ ! -f /usr/bin/s3cmd ]
then
	"${install_s3_cmd_script}" "" "assets"
	"${initialise_datastore_settings_assets_script}"
fi

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
application_asset_dirs="$(${GREP} "^WEBROOT_ASSET_DIRECTORIES:" ${HOME}/runtime/application.dat | ${SED} 's/WEBROOT_ASSET_DIRECTORIES://g' | "${SED}" 's/:/ /g')"

for application_assets_directory in ${application_asset_dirs}
do
	asset_bucket="$(${ECHO} "${WEBSITE_URL}-assets-${application_assets_directory}" | ${SED} -e 's/\./-/g' -e 's;/;-;g' -e 's/--/-/g' -e 's/_/-/g')"

	#s3cmd is the only tool I use (I think) that can set bucket policies so we cludge it to make it so
	if [ "${asset_bucket}" != "" ] && [ -f /usr/bin/s3cmd ] && [ "$(${HOSTNAME} | ${GREP} "ws\-")" != "" ]
	then
		# reverse_proxy_ips="$(${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh "config" "reverseproxypublicips/*")"
		"${CP}" ${HOME}/services/datastore/assets/policy/policy-template.json ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
		"${SED}" -i "s/XXXXBUCKET_NAMEXXXX/${asset_bucket}/g" ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
		"${SED}" -i "s/XXXXWEBSITE_URLXXXX/${WEBSITE_URL}/g" ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json

		#for ip in ${reverse_proxy_ips}
		#do
		#        /bin/sed -i '/XXXXRP_PUBLIC_IPXXXX/a "'${ip}'/32",' ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
		#done
		#/bin/sed -zi 's/\(.*\),/\1/' ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
		#/bin/sed -i 's/XXXXRP_PUBLIC_IPXXXX//g' ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
		"${S3CMD}" setpolicy ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json s3://${asset_bucket}

	fi
done
