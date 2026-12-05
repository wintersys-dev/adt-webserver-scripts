#!/bin/sh
#: Name:        SetupFirewallFromCron.sh
#: Purpose:     Cron-triggered guard script that clears stale locks (>20m), prevents overlapping runs, and enforces firewall configuration.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       SetupFirewallFromCron.sh
#:              SetupFirewallFromCron.sh [-h|--help]
#:              Parameters:
#:              None       Executes ${HOME}/services/security/firewall/SetupFirewall.sh under an atomic lockfile.
#:              Environment:
#:              HOME       Root directory of the server deployment toolkit
#:              Dependencies:
#:              - ${HOME}/services/security/firewall/SetupFirewall.sh
#:              - External binaries: echo, grep, cut, find, mkdir, rm
#:              Exit Codes:
#:              0          Firewall setup completed cleanly, or skipped (already running)
#:              1          Missing HOME environment, missing firewall script, or firewall execution failure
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

setup_firewall_script="${HOME}/services/security/firewall/SetupFirewall.sh"

set -e

# Verify that HOME is set in the cron execution environment
if [ -z "${HOME}" ] || [ ! -d "${HOME}" ]
then
	"${ECHO}" "Error: HOME environment variable is unset or invalid." >&2
	exit 1
fi

# Ensure runtime directory exists
runtime_dir="${HOME}/runtime"
lockfile="${runtime_dir}/firewalllock.file"

if [ ! -d "${runtime_dir}" ]
then
	"${MKDIR}" -p "${runtime_dir}"
fi

# Remove any stalled lockfile older than 20 minutes
if [ -f "${lockfile}" ]
then
	"${FIND}" "${lockfile}" -mmin +20 -type f -exec "${RM}" -f {} \; 2>/dev/null || true
fi

# Acquire atomic lockfile to prevent overlapping firewall setup runs
if ! (set -C; : > "${lockfile}") 2>/dev/null
then
	"${ECHO}" "SetupFirewallFromCron.sh already running." >&2
	exit 0
fi

# Guarantee lockfile removal on normal exit or termination signals
cleanup()
{
	"${RM}" -f "${lockfile}"
}
trap cleanup EXIT INT TERM HUP QUIT

# Verify and execute the firewall configuration script
firewall_script="${setup_firewall_script}"
if [ ! -x "${firewall_script}" ]
then
	"${ECHO}" "Error: Firewall setup script missing or not executable at ${firewall_script}" >&2
	exit 1
fi

set +e
"${firewall_script}"
firewall_exit_code="$?"
set -e

if [ "${firewall_exit_code}" -ne 0 ]
then
	"${ECHO}" "Error: SetupFirewall.sh failed with exit code ${firewall_exit_code}." >&2
	exit 1
fi

exit 0
