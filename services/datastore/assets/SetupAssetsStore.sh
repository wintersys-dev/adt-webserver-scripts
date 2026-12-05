#!/bin/sh
#: Name:        SetupAssetsStore.sh
#: Purpose:     This script mounts a bucket from a cloud based datastore and uses it
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SetupAssetsStore.sh [options]
#:              SetupAssetsStore.sh [-h|--help]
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

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
install_s3_cmd_script="${HOME}/installation/InstallS3CMD.sh"
initialise_datastore_settings_assets_script="${HOME}/services/datastore/InitialiseDatastoreSettingsAssets.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
mount_datastore_script="${HOME}/services/datastore/operations/MountDatastore.sh"
sync_to_datastore_script="${HOME}/services/datastore/operations/SyncToDatastore.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"

set -x

if [ ! -f ${HOME}/runtime/INITIAL_CONFIG_SET ]
then
	exit
fi

if [ -f ${HOME}/runtime/APPLICATION_RESTORATION_ACTIVE ]
then
	"${RM}" ${HOME}/runtime/APPLICATION_RESTORATION_ACTIVE
fi

if [ ! -d ${HOME}/logs/assets_preparation ]
then
	"${MKDIR}" -p ${HOME}/logs/assets_preparation
fi

exec 1>>${HOME}/logs/assets_preparation/assets_out.log
exec 2>>${HOME}/logs/assets_preparation/assets_err.log

#if the s3 cache size grows to be greater than 10G, clean it out
s3_cache_size="$(${DU} -h --max-depth=1 /home | ${GREP} s3mount_cache | ${AWK} '{print $1}' | "${GREP}" 'G$' | "${SED}" 's/G//g')"

if [ "${s3_cache_size}" != "" ] && [ "${s3_cache_size}" -gt "10" ]
then
	"${RM}" -r /home/s3mount_cache/*
fi

if [ ! -d /home/s3mount_cache ]
then
	"${MKDIR}" /home/s3mount_cache
fi

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ]
then
	exit
fi

if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:0)" = "1" ]
then
	exit
elif [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:2)" = "1" ]
then
	#As far as I know of the tools I use s3cmd is the only one that can set bucket policies so I have to cludge/force it if we are not using s3cmd already
	if [ ! -f /usr/bin/s3cmd ]
	then
		"${install_s3_cmd_script}" "" "assets"
		"${initialise_datastore_settings_assets_script}"
	fi
fi

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
SECRET_IDENTIFIER="$("${extract_config_value_script}" 'SECRETIDENTIFIER')"
application_asset_dirs="$(${GREP} "^ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT:" ${HOME}/runtime/application.dat | ${SED} 's/ASSET_DIRECTORIES_LINKED_OUTSIDE_WEBROOT://g' | "${SED}" 's/:/ /g')"
webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" ${HOME}/runtime/application.dat | ${AWK} -F':' '{print $NF}')"
export AWS_ACCESS_KEY_ID="$("${extract_config_value_script}" 'S3ACCESSKEY' | "${AWK}" -F'|' '{print $1}')"
export AWS_SECRET_ACCESS_KEY="$("${extract_config_value_script}" 'S3SECRETKEY' | "${AWK}" -F'|' '{print  $1}')"
endpoint="$("${extract_config_value_script}" 'S3HOSTBASE' | "${AWK}" -F'|' '{print  $1}')"
s3fs_gid="$(${ID} -g www-data)"
s3fs_uid="$(${ID} -u www-data)"

for application_assets_directory in ${application_asset_dirs}
do
	if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:baseline)" = "1" ]
	then
		absolute_application_assets_directory="${webroot_directory}/${application_assets_directory}"
	else
		absolute_application_assets_directory="/var/www/outside_webroot/${application_assets_directory}"
	fi

	if [ ! -d ${absolute_application_assets_directory} ] && [ -d ${webroot_directory}/${application_assets_directory} ]
	then
		absolute_application_assets_directory="${webroot_directory}/${application_assets_directory}"
	fi

	if [ ! -d ${absolute_application_assets_directory} ]
	then
		"${MKDIR}" -p ${absolute_application_assets_directory}
	fi

	if [ "$(${MOUNTPOINT} ${absolute_application_assets_directory} | ${GREP} 'is not a mountpoint')" != "" ] && [ "$("${MOUNT}" | "${GREP}" -P "${absolute_application_assets_directory}(?=\s|$)")" = "" ] && [ ! -f ${absolute_application_assets_directory}/ASSETS_SUCCESSFULLY_MOUNTED_DO_NOT_REMOVE ]
	then
		if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:baseline)" = "1" ] && [ "$(${MOUNTPOINT} ${absolute_application_assets_directory} | ${GREP} 'is not a mountpoint')" != "" ] && [ "$("${MOUNT}" | "${GREP}" -P "${absolute_application_assets_directory}(?=\s|$)")" = "" ]
		then
			"${mount_datastore_script}" "asset" "distributed" "${application_assets_directory}"
			"${sync_to_datastore_script}" "asset" "${absolute_application_assets_directory}" "distributed" "${application_assets_directory}"

			if [ ! -f ${absolute_application_assets_directory}/ASSETS_SUCCESSFULLY_MOUNTED_DO_NOT_REMOVE ]
			then
				if [ -d ${absolute_application_assets_directory} ]
				then
					"${RM}" -r ${absolute_application_assets_directory}/*
				fi
			fi
		else
			if [ -d ${absolute_application_assets_directory} ]
			then
				if [ "$(${MOUNTPOINT} ${absolute_application_assets_directory} | ${GREP} 'is not a mountpoint')" != "" ] && [ "$("${MOUNT}" | "${GREP}" -P "${absolute_application_assets_directory}(?=\s|$)")" = "" ]
				then
					if [ "$(${FIND}  ${absolute_application_assets_directory} -empty -type f -exec command {} \;)" = "" ]
					then
						"${RM}" -r ${absolute_application_assets_directory}/*
					fi
				fi
			fi
		fi

		asset_bucket="$(${ECHO} "${WEBSITE_URL}-assets-${application_assets_directory}" | ${SED} -e 's/\./-/g' -e 's;/;-;g' -e 's/--/-/g' -e 's/_/-/g')"

		if [ "$("${check_config_value_script}" PERSISTASSETSTODATASTORE:2)" = "1" ]
		then
			"${CP}" ${HOME}/services/datastore/assets/policy/policy-template.json ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
			"${SED}" -i "s/XXXXBUCKET_NAMEXXXX/${asset_bucket}/g" ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
			"${SED}" -i "s/XXXXWEBSITE_URLXXXX/${WEBSITE_URL}-${SECRET_IDENTIFIER}/g" ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json
			"${S3CMD}" setpolicy ${HOME}/runtime/datastore_workarea/policy-${asset_bucket}.json s3://${asset_bucket}
		fi

		if [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs:repo')" = "1" ] || [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:s3fs:source')" = "1" ]
		then
			"${CP}" ${HOME}/services/datastore/assets/config/s3fs.conf ${HOME}/runtime/s3fs.conf
			"${SED}" -i -e "s/XXXXS3UIDXXXX/${s3fs_uid}/g" -e "s/XXXXS3GIDXXXX/${s3fs_gid}/g" -e "s;XXXXENDPOINTXXXX;${endpoint};g" ${HOME}/runtime/s3fs.conf
			password_file="$(${GREP} "passwd_file" ${HOME}/runtime/s3fs.conf | ${AWK} -F'=' '{print $NF}')"
			"${ECHO}" "${AWS_ACCESS_KEY_ID}:${AWS_SECRET_ACCESS_KEY}" > ${password_file}
			"${CHMOD}" 600 ${password_file}

			options="-o "
			for option in $("${CAT}" ${HOME}/runtime/s3fs.conf)
			do
				options="${options}${option},"
			done
			options="$(${ECHO} ${options} | ${SED} 's/,$//g')"

			"${S3FS}" ${options} ${asset_bucket} ${absolute_application_assets_directory}
		elif [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof:binary')" = "1" ] || [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:goof:source')" = "1" ]
		then
			if [ ! -d /root/.aws ]
			then
				"${MKDIR}" /root/.aws
			fi

			"${CHMOD}" 755 /root/.aws
			"${ECHO}" "[default]" > /root/.aws/credentials
			"${ECHO}" "aws_access_key_id = ${AWS_ACCESS_KEY_ID}" >> /root/.aws/credentials
			"${ECHO}" "aws_secret_access_key = ${AWS_SECRET_ACCESS_KEY}" >> /root/.aws/credentials
			"${CHMOD}" 600 /root/.aws/credentials

			"${CP}" ${HOME}/services/datastore/assets/config/goofys.conf ${HOME}/runtime/goofys.conf

			"${SED}" -i -e "s/XXXXS3UIDXXXX/${s3fs_uid}/g" -e "s/XXXXS3GIDXXXX/${s3fs_gid}/g" -e "s;XXXXENDPOINTXXXX;${endpoint};g" ${HOME}/runtime/goofys.conf

			options=" "
			for option in $("${CAT}" ${HOME}/runtime/goofys.conf)
			do
				options="${options}${option} "
			done

			"${GOOFYS}" ${options} ${asset_bucket} ${absolute_application_assets_directory}
		elif [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:geesefs:binary')" = "1" ] || [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:geesefs:source')" = "1" ]
		then
			if [ ! -d /root/.aws ]
			then
				"${MKDIR}" /root/.aws
			fi
			"${CHMOD}" 755 /root/.aws
			"${ECHO}" "[default]" > /root/.aws/credentials
			"${ECHO}" "aws_access_key_id = ${AWS_ACCESS_KEY_ID}" >> /root/.aws/credentials
			"${ECHO}" "aws_secret_access_key = ${AWS_SECRET_ACCESS_KEY}" >> /root/.aws/credentials

			"${CP}" ${HOME}/services/datastore/assets/config/geesefs.conf ${HOME}/runtime/geesefs.conf
			"${SED}" -i -e "s/XXXXS3UIDXXXX/${s3fs_uid}/g" -e "s/XXXXS3GIDXXXX/${s3fs_gid}/g" -e "s;XXXXENDPOINTXXXX;${endpoint};g" ${HOME}/runtime/geesefs.conf

			options=" "
			for option in $("${CAT}" ${HOME}/runtime/geesefs.conf)
			do
				options="${options}${option} "
			done

			"${GEESEFS}" ${options} ${asset_bucket} ${absolute_application_assets_directory}
		elif [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:rclone:repo')" = "1" ] || [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:rclone:binary')" = "1" ] || [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:rclone:source')" = "1" ] || [ "$("${check_build_style_script}" 'DATASTOREMOUNTTOOL:rclone:script')" = "1" ]
		then
			"${CP}" ${HOME}/services/datastore/assets/config/rclone.conf ${HOME}/runtime/rclone.conf
			"${SED}" -i -e "s/XXXXS3UIDXXXX/${s3fs_uid}/g" -e "s/XXXXS3GIDXXXX/${s3fs_gid}/g" -e "s;XXXXENDPOINTXXXX;${endpoint};g" ${HOME}/runtime/rclone.conf

			options=" "
			for option in $("${CAT}" ${HOME}/runtime/rclone.conf)
			do
				options="${options}${option} "
			done
			"${RCLONE}" mount ${options} s3:${asset_bucket} ${absolute_application_assets_directory} &
		fi

		"${SLEEP}" 10

		if [ "$(${MOUNTPOINT} ${absolute_application_assets_directory} | ${GREP} 'is a mountpoint')" != "" ] &&  [ "$("${MOUNT}" | "${GREP}" -P "${absolute_application_assets_directory}(?=\s|$)")" != "" ]
		then
			"${TOUCH}" ${absolute_application_assets_directory}/ASSETS_SUCCESSFULLY_MOUNTED_DO_NOT_REMOVE
			#put a htccess file there to restrict access regardless of webserver type the webserver will use it if it can
			"${ECHO}" '<FilesMatch "\.php$">
			Order deny,allow
			Deny from all
			</FilesMatch>' > ${absolute_application_assets_directory}/.htaccess
			"${CHOWN}" www-data:www-data ${directory}/.htaccess
			"${CHMOD}" 400 ${directory}/.htaccess
		fi
	fi
done
