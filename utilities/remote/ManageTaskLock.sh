#!/bin/sh
#: Name:        ManageTaskLock.sh
#: Purpose:     Atomic distributed task mutex using ADT's native remote database connection utilities.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ManageTaskLock.sh "<action>" "<task_name>" [ttl_seconds]
#:              ManageTaskLock.sh [-h|--help]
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

	if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
	then
		"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
		exit 0
	fi

	export HOME
else
	/bin/echo "Error: Application root configuration file missing at /home/homedir.dat" >&2
	exit 2
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
connect_to_remote_postgres_script="${HOME}/utilities/remote/ConnectToRemotePostgres.sh"
connect_to_remote_my_sql_script="${HOME}/utilities/remote/ConnectToRemoteMySQL.sh"

action="${1:-}"
task_name="${2:-}"
ttl="${3:-900}"

if [ -z "${action}" ] || [ -z "${task_name}" ]
then
	"${ECHO}" "Usage: $0 <acquire|renew|release> <task_name> [ttl_seconds]" >&2
	exit 2
fi

case "${ttl}" in
	''|*[!0-9]*)
		"${ECHO}" "Error: ttl_seconds must be a positive integer." >&2
		exit 2
		;;
esac

node_id="$(${HOSTNAME})"
ops_db="${ADT_DB_NAME:-adt_ops}"
DB_TYPE="$("${extract_config_value_script}" 'DATABASEINSTALLATIONTYPE')"
DB_DBAAS_TYPE="$("${extract_config_value_script}" 'DATABASEDBaaSINSTALLATIONTYPE')"
safe_task="$(${ECHO} "${task_name}" | ${SED} 's/[^a-zA-Z0-9_.-]/_/g')"
if "${ECHO}" "${DB_TYPE} ${DB_DBAAS_TYPE}" | "${GREP}" -qi "postgres"
then
	pg_conn="${connect_to_remote_postgres_script}"

	case "${action}" in
		acquire)
			sql="WITH upserted AS (
				INSERT INTO adt_task_locks (task_name, locked_by, acquired_at, expires_at)
				VALUES ('${safe_task}', '${node_id}', EXTRACT(EPOCH FROM NOW())::BIGINT, EXTRACT(EPOCH FROM NOW())::BIGINT + ${ttl})
				ON CONFLICT (task_name) DO UPDATE
				SET locked_by   = EXCLUDED.locked_by,
					acquired_at = EXCLUDED.acquired_at,
					expires_at  = EXCLUDED.expires_at
				WHERE adt_task_locks.expires_at < EXTRACT(EPOCH FROM NOW())::BIGINT
				RETURNING locked_by
			)
			SELECT COUNT(*) FROM upserted WHERE locked_by = '${node_id}';"

			won="$(ADT_DB_NAME="${ops_db}" "${pg_conn}" "${sql}" 2>/dev/null | "${TR}" -d ' \t\r\n' | "${GREP}" -x '1' || true)"

			if [ "${won}" = "1" ]
			then
				exit 0
			else
				exit 1
			fi
			;;
		renew)
			sql="WITH updated AS (
				UPDATE adt_task_locks
				SET expires_at = EXTRACT(EPOCH FROM NOW())::BIGINT + ${ttl}
				WHERE task_name = '${safe_task}'
				AND locked_by = '${node_id}'
				AND expires_at >= EXTRACT(EPOCH FROM NOW())::BIGINT
				RETURNING 1
			)
			SELECT COUNT(*) FROM updated;"

			renewed="$(ADT_DB_NAME="${ops_db}" "${pg_conn}" "${sql}" 2>/dev/null | "${TR}" -d ' \t\r\n' | "${GREP}" -x '1' || true)"

			if [ "${renewed}" = "1" ]
			then
				exit 0
			else
				exit 1
			fi
			;;
		release)
			sql="DELETE FROM adt_task_locks WHERE task_name = '${safe_task}' AND locked_by = '${node_id}';"
			ADT_DB_NAME="${ops_db}" "${pg_conn}" "${sql}" >/dev/null 2>&1 || true
			exit 0
			;;
		*)
			"${ECHO}" "Error: Unknown action (${action})." >&2
			exit 2
			;;
	esac
else
	mysql_conn="${connect_to_remote_my_sql_script}"

	case "${action}" in
		acquire)
			won="$(${ECHO} "
				INSERT INTO adt_task_locks (task_name, locked_by, acquired_at, expires_at)
				VALUES ('${safe_task}', '${node_id}', UNIX_TIMESTAMP(), UNIX_TIMESTAMP() + ${ttl})
				ON DUPLICATE KEY UPDATE
				locked_by   = IF(expires_at < UNIX_TIMESTAMP(), VALUES(locked_by), locked_by),
				acquired_at = IF(expires_at < UNIX_TIMESTAMP(), VALUES(acquired_at), acquired_at),
				expires_at  = IF(expires_at < UNIX_TIMESTAMP(), VALUES(expires_at), expires_at);
				SELECT IF(ROW_COUNT() > 0, 1, 0);" | ADT_DB_NAME="${ops_db}" "${mysql_conn}" 2>/dev/null | ${TR} -d ' |+-' | "${GREP}" -x '1' || true)"

			if [ "${won}" = "1" ]
			then
				exit 0
			else
				exit 1
			fi
			;;
		renew)
			renewed="$(${ECHO} "
				UPDATE adt_task_locks
				SET expires_at = UNIX_TIMESTAMP() + ${ttl}
				WHERE task_name = '${safe_task}'
				AND locked_by = '${node_id}'
				AND expires_at >= UNIX_TIMESTAMP();
				SELECT COUNT(*) FROM adt_task_locks
				WHERE task_name = '${safe_task}'
				AND locked_by = '${node_id}'
				AND expires_at >= UNIX_TIMESTAMP();" | ADT_DB_NAME="${ops_db}" "${mysql_conn}" 2>/dev/null | ${TR} -d ' |+-' | "${GREP}" -x '1' || true)"

			if [ "${renewed}" = "1" ]
			then
				exit 0
			else
				exit 1
			fi
			;;
		release)
			"${ECHO}" "DELETE FROM adt_task_locks WHERE task_name = '${safe_task}' AND locked_by = '${node_id}';" | ADT_DB_NAME="${ops_db}" "${mysql_conn}" >/dev/null 2>&1 || true
			exit 0
			;;
		*)
			"${ECHO}" "Error: Unknown action (${action})." >&2
			exit 2
			;;
	esac
fi
