#!/bin/sh
#: Name:        ConnectToRemoteMySQL.sh
#: Purpose:     Connect to the remote MySQL or MariaDB database and execute a query if
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConnectToRemoteMySQL.sh [options]
#:              ConnectToRemoteMySQL.sh [-h|--help]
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

SERVER_USER="$("${extract_config_value_script}" 'SERVERUSER')"
SERVER_USER_PASSWORD="$("${extract_config_value_script}" 'SERVERUSERPASSWORD')"
DATABASE_INSTALLATION_TYPE="$("${extract_config_value_script}" 'DATABASEINSTALLATIONTYPE')"
SUDO="${ECHO} ${SERVER_USER_PASSWORD} | ${SUDO} -S "

verify_cert=""
ssl=""
if [ "${DATABASE_INSTALLATION_TYPE}" = "Maria" ]
then
	mysql="${MARIADB}"
	ssl=" --ssl "
elif [ "${DATABASE_INSTALLATION_TYPE}" = "MySQL" ]
then
	mysql="${MYSQL}"
	ssl=" --ssl "
elif [ "${DATABASE_INSTALLATION_TYPE}" = "DBaaS" ]
then
	if [ -f /usr/bin/mariadb ]
	then
		mysql="${MARIADB}"
		verify_cert=" --ssl-verify-server-cert=true --ssl-ca ${HOME}/runtime/DBaaS_CERT "
	elif [ -f /usr/bin/mysql ]
	then
		mysql="${MYSQL}"
		verify_cert=" --ssl-mode=VERIFY_IDENTITY --ssl-ca ${HOME}/runtime/DBaaS_CERT "
	fi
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
	DB_N="${ADT_DB_NAME}"
else
	DB_N="$("${extract_config_value_script}" 'DBNAME')"
fi

if [ "$("${check_config_value_script}" DATABASEINSTALLATIONTYPE:DBaaS)" = "1" ]
then
	HOST="$("${extract_config_value_script}" 'DBIDENTIFIER')"
else
	if [ ! -f ${HOME}/runtime/DATABASE_IP ]
	then
		HOST="$("${list_from_datastore_script}" "config" "databaseip/*")"
		if [ "${HOST}" != "" ]
		then
			"${ECHO}" ${HOST} > ${HOME}/runtime/DATABASE_IP
		fi
	else
		HOST="$(${CAT} ${HOME}/runtime/DATABASE_IP)"
	fi
fi

DB_PORT="$("${extract_config_value_script}" 'DBPORT')"

credentials_file=${HOME}/.mysql-credentials.cnf
"${ECHO}" "[client]" > ${credentials_file}
"${ECHO}" "user=${DB_U}" >> ${credentials_file}
"${ECHO}" "password=${DB_P}" >> ${credentials_file}
"${ECHO}" "port=${DB_PORT}" >> ${credentials_file}
"${ECHO}" "host=${HOST}" >> ${credentials_file}
"${CHMOD}" 600 ${credentials_file}

if [ "${sql_command}" != "" ]
then
	${mysql} --defaults-extra-file=${credentials_file} ${ssl} ${verify_cert} --silent -N --raw -A ${DB_N} -e "${sql_command}"
else
	${mysql} --defaults-extra-file=${credentials_file} ${ssl} ${verify_cert} -A ${DB_N}
fi
