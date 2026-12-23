#!/bin/sh
#: Name:        InstallApplication.sh
#: Purpose:     Installs or restores application source code into /var/www/html
#:              from virgin, baseline git repository, or S3 temporal backup archives,
#:              safely pausing delta sync and realigning the sync cursor on restore.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallApplication.sh [archive_id]
#:              InstallApplication.sh [-h|--help]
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
if [ ! -r /home/homedir.dat ]
then
	"${ECHO}" "Error: /home/homedir.dat missing" >&2
	exit 1
fi

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
extract_config_values_script="${HOME}/utilities/config/ExtractConfigValues.sh"
#install_application_language_libraries_script="${HOME}/installation/InstallApplicationLanguageLibraries.sh"
#configure_application_language_settings_script="${HOME}/application/configuration/ConfigureApplicationLanguageSettings.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
#install_application_tooling_script="${HOME}/installation/InstallApplicationTooling.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
install_virgin_application_script="${HOME}/application/installation/InstallVirginApplication.sh"
clone_repository_script="${HOME}/services/git/CloneRepository.sh"
apply_application_branding_script="${HOME}/application/branding/ApplyApplicationBranding.sh"
get_from_datastore_script="${HOME}/services/datastore/operations/GetFromDatastore.sh"
check_if_application_is_installed_script="${HOME}/application/monitoring/CheckIfApplicationIsInstalled.sh"


if [ ! -d ${HOME}/logs/application_installation ]
then
	"${MKDIR}" -p ${HOME}/logs/application_installation
fi

log_file="installation_out_$(${DATE} | ${SED} 's/ //g')"
err_file="installation_err_$(${DATE} | ${SED} 's/ //g')"

"${ECHO}" "Log file is at: ${HOME}/logs/application_installation/${log_file}"
"${ECHO}" "Error file is at: ${HOME}/logs/application_installation/${err_file}"

exec 1>>${HOME}/logs/application_installation/${log_file}
exec 2>>${HOME}/logs/application_installation/${err_file}

archive_id="${1}"

if [ "${archive_id}" != "" ]
then
	archive_id="$(${ECHO} ${archive_id} | ${SED} 's/archive/ARCHIVE/g')"
	archive_id="$(${ECHO} .${archive_id} | ${SED} -e 's/_/-/g' -e 's/ARCHIVE-/ARCHIVE\./g')"
fi

WEBSITE_URL="$("${extract_config_value_script}" 'WEBSITEURL')"
BUILD_ARCHIVE_CHOICE="$("${extract_config_value_script}" 'BUILDARCHIVECHOICE' | ${TR} '[:upper:]' '[:lower:]')"
BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
WEBSITE_SUBDOMAIN="$(${ECHO} ${WEBSITE_URL} | ${AWK} -F'.' '{print $1}')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
APPLICATION_REPOSITORY_PROVIDER="$("${extract_config_value_script}" 'APPLICATIONREPOSITORYPROVIDER')"
APPLICATION_REPOSITORY_OWNER="$("${extract_config_value_script}" 'APPLICATIONREPOSITORYOWNER')"
APPLICATION_REPOSITORY_USERNAME="$("${extract_config_value_script}" 'APPLICATIONREPOSITORYUSERNAME')"
APPLICATION_REPOSITORY_TOKEN="$("${extract_config_value_script}" 'APPLICATIONREPOSITORYTOKEN')"
APPLICATION_BASELINE_SOURCECODE_REPOSITORY="$("${extract_config_values_script}" 'APPLICATIONBASELINESOURCECODEREPOSITORY' 'stripped' | "${SED}" 's/ /:/g')"

ready_flag="${HOME}/runtime/WEBSERVER_READY"
paused_ready_flag="${ready_flag}.$$"

# Pause syncing BEFORE touching /var/www/html if this node is already live
if [ -f "${ready_flag}" ]
then
	"${MV}" -f "${ready_flag}" "${paused_ready_flag}"
fi

# Guarantee WEBSERVER_READY.$$ is restored on ANY exit (success, error, or signal)
restore_webserver_ready() {
	if [ -f "${paused_ready_flag}" ]
	then
		"${MV}" -f "${paused_ready_flag}" "${ready_flag}"
	fi
}

trap 'restore_webserver_ready' EXIT INT TERM HUP

if [ -d /var/www/html ]
then
	"${FIND}" /var/www/html -mindepth 1 -delete 2>/dev/null
else
	"${MKDIR}" -p /var/www/html
fi

#if [ "${archive_id}" = "" ]
#then
	# First make sure that the php modules required for the current application are installed to satisfy any checks that are issued during installation
	#"${install_application_language_libraries_script}" ${BUILDOS}
	#"${configure_application_language_settings_script}"
#	"${run_service_command_script}" php${PHP_VERSION}-fpm restart 2>/dev/null
#fi

#"${install_application_tooling_script}" "${BUILDOS}" "pre"

cd /var/www/html

if [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:virgin)" = "1" ] && [ "${BUILD_ARCHIVE_CHOICE}" = "virgin" ] && [ "${APPLICATION}" != "none" ]
then
	"${install_virgin_application_script}"
elif [ "$("${check_config_value_script}" BUILDARCHIVECHOICE:baseline)" = "1" ] && [ "${BUILD_ARCHIVE_CHOICE}" = "baseline" ]
then
	export REPOSITORY_TOKEN="${APPLICATION_REPOSITORY_TOKEN}"
	"${clone_repository_script}" "${APPLICATION_BASELINE_SOURCECODE_REPOSITORY}" "main" "/var/www/html"
	unset REPOSITORY_TOKEN
	"${apply_application_branding_script}"
elif [ "$(${ECHO} 'hourly daily weekly monthly bimonthly' | "${GREP}" ${BUILD_ARCHIVE_CHOICE})" != "" ]
then
	cd ${HOME}
	"${get_from_datastore_script}" "backup-webroot" "applicationsourcecode.tar.gz${archive_id}" "." "${BUILD_ARCHIVE_CHOICE}"
	"${TAR}" xzf "${HOME}/applicationsourcecode.tar.gz${archive_id}" -C /var/www/html
	"${RM}" -f "${HOME}/applicationsourcecode.tar.gz${archive_id}"
fi

# Reset shadow directory and align sync cursor if webroot syncing is enabled
if [ "$("${check_config_value_script}" SYNCWEBROOTS:1)" = "1" ]
then
	"${RM}" -rf /var/www/html1
	restored_last_id="0"
	if [ -f /var/www/html/.adt_last_applied_id ]
	then
		restored_last_id="$(${CAT} /var/www/html/.adt_last_applied_id 2>/dev/null || ${ECHO} "0")"
		"${RM}" -f /var/www/html/.adt_last_applied_id
	fi

	for sync_state_dir in "${HOME}/runtime/filesystem_sync/webroot-sync" "${HOME}/runtime/filesystem_sync_s3/webroot-sync"
	do
		"${MKDIR}" -p "${sync_state_dir}"
		"${ECHO}" "${restored_last_id}" > "${sync_state_dir}/.last_applied_id"
		if [ -f "${paused_ready_flag}" ]
		then
			"${TOUCH}" "${sync_state_dir}/.reinstalled"
		fi
	done
else
	"${RM}" -f /var/www/html/.adt_last_applied_id
fi

if [ "$("${check_if_application_is_installed_script}" | ${GREP} 'APPLICATION_INSTALLED:1')" != "" ]
then
	"${TOUCH}" ${HOME}/runtime/BESPOKE_APPLICATION_INSTALLED
fi

#"${install_application_tooling_script}" "${BUILDOS}" "post"
"${TOUCH}" ${HOME}/runtime/IMMUTABLE-WEBROOT-OFF
"${TOUCH}" ${HOME}/runtime/MUTABLE-WEBROOT-ON
"${RM}" -rf /var/www/html/.git

# Re-enable syncing if this was a reinstall on a live node
restore_webserver_ready
