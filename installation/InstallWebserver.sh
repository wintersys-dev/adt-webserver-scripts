#!/bin/sh
#: Name:        InstallWebserver.sh
#: Purpose:     Reads and executes the explicit webserver command from webserver.conf
#: Author:      Peter Winter
#: Date:        24/12/2026
#: Version:     1.3
set -eu

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]; then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }

WEBSERVER_CONFIG="${WEBSERVER_CONFIG:-${HOME}/installation/webserver.conf}"
[ -r "${WEBSERVER_CONFIG}" ] || die "Missing webserver config: ${WEBSERVER_CONFIG}"

CMD_LINE="$("${GREP:-grep}" -vE '^[[:space:]]*(#|$)' "${WEBSERVER_CONFIG}" | "${HEAD:-head}" -n 1)"
[ -n "${CMD_LINE}" ] || die "No command defined in ${WEBSERVER_CONFIG}"

# Expand ${HOME} safely and append any extra CLI overrides passed to InstallWebserver.sh
eval "set -- ${CMD_LINE} \"\$@\""
[ -x "$1" ] || die "Webserver installer not executable: $1"

exec "$@"
