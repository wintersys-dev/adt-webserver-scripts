#!/bin/sh
#: Name:        EmergencyRestoration.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (EmergencyRestoration.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       EmergencyRestoration.sh [options]
#:              EmergencyRestoration.sh [-h|--help]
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

list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
install_application_script="${HOME}/application/InstallApplication.sh"
initialise_application_configuration_script="${HOME}/application/configuration/InitialiseApplicationConfiguration.sh"

if [ ! -d ${HOME}/logs/emergency_restoration ]
then
	"${MKDIR}" -p ${HOME}/logs/emergency_restoration
fi

log_file="restoration_out_$(${DATE} | ${SED} 's/ //g')"
err_file="restoration_err_$(${DATE} | ${SED} 's/ //g')"

"${ECHO}" "Log file is at: ${HOME}/logs/emergency_restoration/${log_file}"
"${ECHO}" "Error file is at: ${HOME}/logs/emergency_restoration/${err_file}"

exec 1>>${HOME}/logs/emergency_restoration/${log_file}
exec 2>>${HOME}/logs/emergency_restoration/${err_file}

archive_id="$("${list_from_datastore_script}" "config" "ACTIVATE_RESTORATION.ARCHIVE" | ${SED} 's/ACTIVATE_RESTORATION\.//g')"
archive_id="$(${ECHO} ${archive_id} | ${TR} '[:upper:]' '[:lower:]')"

if [ ! -d ${HOME}/runtime/restoration_archives/${archive_id} ]
then
	"${MKDIR}" -p ${HOME}/runtime/restoration_archives/${archive_id}
fi

mounts=$("${MOUNT}" | "${GREP}" -o "/var/www/html/.*" | "${AWK}" '{print $1}')

for mount in ${mounts}
do
	"${UMOUNT}" ${mount}
done

"${MV}" /var/www/html ${HOME}/runtime/restoration_archives/${archive_id}

"${TOUCH}" ${HOME}/runtime/APPLICATION_RESTORATION_ACTIVE
DB_N="$("${extract_config_value_script}" 'DBNAME' | "${SED}" 's/_archive.*//g')"
DB_N1="$(${ECHO} .${archive_id} | ${SED} -e 's/\./_/g' -e 's/-/_/g')"
DB_N2="$("${extract_config_value_script}" 'DBNAME')"
"${GREP}" -rlZ ${DB_N2} ${HOME}/runtime | "${XARGS}" -0 "${SED}" -i "s/${DB_N2}/${DB_N}${DB_N1}/g"
"${GREP}" -rlZ ${DB_N2} /var/www/html | "${XARGS}" -0 "${SED}" -i "s/${DB_N2}/${DB_N}${DB_N1}/g"
"${install_application_script}" ${archive_id}
"${initialise_application_configuration_script}"
"${RM}" ${HOME}/runtime/APPLICATION_RESTORATION_ACTIVE
