#!/bin/sh
#: Name:        ConnectToRemotePostgres.sh
#: Purpose:     Connect to the remote Postgres database and execute a query if
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConnectToRemotePostgres.sh [options]
#:              ConnectToRemotePostgres.sh [-h|--help]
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
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"

if [ "$(${HOSTNAME} | ${GREP} "\-rp-")" != "" ] || [ "$(${HOSTNAME} | ${GREP} "\-auth-")" != "" ]
then
	"${ECHO}" "Can't connect to database from this machine type"
	exit
fi

num_args="$#"
count="1"
sql_command=""

while [ "${num_args}" != "0" ] && [ "${count}" -le "${num_args}" ]
do
	sql_command="${sql_command} ${1}"
	count="$((count + 1))"
	shift
done

SERVER_USER="$("${extract_config_value_script}" 'SERVERUSER')"
SERVER_USER_PASSWORD="$("${extract_config_value_script}" 'SERVERUSERPASSWORD')"
SUDO="${ECHO} ${SERVER_USER_PASSWORD} | ${SUDO} -S "

DB_U="$("${extract_config_value_script}" 'DBUSERNAME')"
DB_P="$("${extract_config_value_script}" 'DBPASSWORD')"

if [ "$(${ECHO} ${DB_U} | ${GREP} ':::')" != "" ]
then
	DB_U="$(${ECHO} ${DB_U} | ${AWK} -F':::' '{print $1}')"
fi
if [ "$(${ECHO} ${DB_P} | ${GREP} ':::')" != "" ]
then
	DB_P="$(${ECHO} ${DB_P} | ${AWK} -F':::' '{print $1}')"
fi

if [ -n "${ADT_DB_NAME}" ]
then
	DB_N="$(${ECHO} "${ADT_DB_NAME}" | ${TR} '[:upper:]' '[:lower:]')"
else
	DB_N="$("${extract_config_value_script}" 'DBNAME' | "${TR}" '[:upper:]' '[:lower:]')"
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
	export PGSSLMODE=verify-full
	export PGSSLROOTCERT="${HOME}/runtime/DBaaS_CERT"
else
	HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
	HOST2="$("${list_from_datastore_script}" "config" "databasepublicip/*")"
	export PGSSLMODE=require
fi

DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

if [ "${sql_command}" != "" ]
then
	PGPASSWORD="${DB_P}" "${PSQL}" -t -U ${DB_U} -h ${HOST} -p ${DB_PORT} ${DB_N} -c "${sql_command}"
else
	PGPASSWORD="${DB_P}" "${PSQL}" -U ${DB_U} -h ${HOST} -p ${DB_PORT} ${DB_N}
fi
