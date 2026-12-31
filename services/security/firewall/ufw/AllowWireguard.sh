#!/bin/sh
#: Name:        AllowWireguard.sh
#: Purpose:     Provisions idempotent UFW rules permitting WireGuard tunnel traffic on non-reverse-proxy hosts.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       AllowWireguard.sh
#:              AllowWireguard.sh [-h|--help]
#:              Parameters:
#:              None       Reads SSHPORT and AUTHENTICATORTYPE from configuration and enforces UFW port rules.
#:              Environment:
#:              HOME       Resolved automatically from /home/homedir.dat and exported
#:              Dependencies:
#:              - /home/homedir.dat
#:              - ${HOME}/utilities/config/ExtractConfigValue.sh
#:              - /usr/sbin/ufw
#:              - External binaries: cat, echo, printf, grep, cut, hostname, sleep
#:              Exit Codes:
#:              0          UFW WireGuard rule verified or not applicable; no changes made
#:              1          Missing /home/homedir.dat, missing config values, or UFW execution failure
#:              10         Active UFW ruleset updated with WireGuard port allocation (signals ReloadFirewall.sh)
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
####################################################################################
set -e

# Resolve the server toolkit root directory from /home/homedir.dat
if [ -r /home/homedir.dat ]
then
	HOME="$(cat /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

	if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
	then
		"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
		exit 0
	fi

	export HOME
else
	"${ECHO}" "Application framework configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"

if [ -z "${HOME}" ] || [ ! -d "${HOME}" ]
then
	"${ECHO}" "Error: Resolved HOME directory '${HOME}' is invalid." >&2
	exit 1
fi

config_extractor="${extract_config_value_script}"
if [ ! -x "${config_extractor}" ]
then
	"${ECHO}" "Error: ExtractConfigValue.sh missing or not executable at ${config_extractor}" >&2
	exit 1
fi

set +e
SSH_PORT="$("${config_extractor}" 'SSHPORT')"
AUTHENTICATOR_TYPE="$("${config_extractor}" 'AUTHENTICATORTYPE')"
set -e

if [ "${AUTHENTICATOR_TYPE}" != "wire-guard" ]
then
	exit 0
fi

host_name="$(${HOSTNAME})"
case "${host_name}" in
	*-rp-*)
		exit 0
		;;
esac

if [ -z "${SSH_PORT}" ]
then
	"${ECHO}" "Error: Required configuration value (SSHPORT) is missing for WireGuard." >&2
	exit 1
fi

if ! [ "${SSH_PORT}" -eq "${SSH_PORT}" ] 2>/dev/null
then
	"${ECHO}" "Error: SSHPORT '${SSH_PORT}' is not a valid integer." >&2
	exit 1
fi

if [ ! -x /usr/sbin/ufw ]
then
	"${ECHO}" "Error: ${UFW} not found or not executable." >&2
	exit 1
fi

wireguard_port=$((SSH_PORT + 1))

set +e
ufw_status="$(${UFW} status 2>/dev/null)"
set -e

updated="0"

if ! printf '%s\n' "${ufw_status}" | "${GREP}" -Eq "^${wireguard_port}(/(tcp|udp))?[[:space:]]+ALLOW([[:space:]]|$)"
then
	"${UFW}" allow "${wireguard_port}" >/dev/null
	"${SLEEP}" 2
	updated="1"
fi

if [ "${updated}" = "1" ]
then
	exit 10
else
	exit 0
fi
