#!/bin/sh
#: Name:        PurgeWebserver.sh
#: Purpose:     Unified webserver purge wrapper for The Wintersys Agile Deployment Toolkit
#: Author:      Peter Winter
#: Date:        23/12/2026
#: Version:     1.0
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

TARGET="all"
EXTRA_ARGS=""

while [ "$#" -gt 0 ]; do
	case "$1" in
		--webserver)   TARGET="$2"; shift 2 ;;
		--remove-data) EXTRA_ARGS="--remove-data"; shift ;;
		-h|--help)
			echo "Usage: $0 [--webserver nginx|freenginx|apache|lighttpd|all] [--remove-data]"
			exit 0 ;;
		*) echo "ERROR: Unknown argument: $1" >&2; exit 1 ;;
	esac
done

[ "$(id -u)" -eq 0 ] || { echo "ERROR: Run as root." >&2; exit 1; }

run_purge() {
	SCRIPT="$1"
	if [ -x "${SCRIPT}" ]; then
		# shellcheck disable=SC2086
		"${SCRIPT}" ${EXTRA_ARGS}
	fi
}

case "${TARGET}" in
	nginx|freenginx)
		run_purge "${HOME}/installation/nginx/PurgeNginx.sh"
		;;
	apache)
		run_purge "${HOME}/installation/apache/PurgeApache.sh"
		;;
	lighttpd)
		run_purge "${HOME}/installation/lighttpd/PurgeLighttpd.sh"
		;;
	all)
		run_purge "${HOME}/installation/nginx/PurgeNginx.sh"
		run_purge "${HOME}/installation/apache/PurgeApache.sh"
		run_purge "${HOME}/installation/lighttpd/PurgeLighttpd.sh"
		;;
	*)
		echo "ERROR: Unsupported webserver target: ${TARGET}" >&2
		exit 1
		;;
esac
