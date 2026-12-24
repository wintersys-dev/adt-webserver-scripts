#!/bin/sh
#: Name:        InstallWebserver.sh
#: Purpose:     Dispatches to nginx, apache, or lighttpd using its subdirectory webserver.conf
#: Author:      Peter Winter
#: Date:        24/12/2026
#: Version:     1.4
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

# Default to toolkit variable if set in Environment.sh, otherwise nginx
ENGINE="${WEBSERVER_CHOICE:-${WEBSERVER:-nginx}}"

# Allow --engine nginx|apache|lighttpd as first CLI flag while preserving remaining overrides
if [ "${1:-}" = "--engine" ]; then
	[ "$#" -ge 2 ] || die "Missing value for --engine"
	ENGINE="$2"
	shift 2
fi

case "${ENGINE}" in
	nginx|apache|lighttpd) ;;
	*) die "Unsupported webserver engine: ${ENGINE} (expected: nginx, apache, lighttpd)" ;;
esac

WEBSERVER_CONFIG="${HOME}/installation/${ENGINE}/webserver.conf"
[ -r "${WEBSERVER_CONFIG}" ] || die "Missing webserver config: ${WEBSERVER_CONFIG}"

CMD_LINE="$("${GREP:-grep}" -vE '^[[:space:]]*(#|$)' "${WEBSERVER_CONFIG}" | "${HEAD:-head}" -n 1)"
[ -n "${CMD_LINE}" ] || die "No command defined in ${WEBSERVER_CONFIG}"

# Expand ${HOME} safely and append any extra CLI overrides passed to InstallWebserver.sh
eval "set -- ${CMD_LINE} \"\$@\""
[ -x "$1" ] || die "Webserver installer not executable: $1"

exec "$@"

