#!/bin/sh
#: Name:        IsDatabaseUp.sh
#: Purpose:     Runs a check to see if the database is up and running
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       IsDatabaseUp.sh [options]
#:              IsDatabaseUp.sh [-h|--help]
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

connect_to_remote_my_sql_script="${HOME}/utilities/remote/ConnectToRemoteMySQL.sh"
connect_to_remote_postgres_script="${HOME}/utilities/remote/ConnectToRemotePostgres.sh"

if [ ! -f ${HOME}/runtime/INSTALLED_SUCCESSFULLY ]
then
	exit
fi

"${connect_to_remote_my_sql_script}" "exit"
if [ "$?" = "0" ]
then
	"${ECHO}" "1"
else
	"${connect_to_remote_postgres_script}" "\q"
	if [ "$?" = "0" ]
	then
		"${ECHO}" "1"
	else
		"${ECHO}" "9"
	fi
fi
