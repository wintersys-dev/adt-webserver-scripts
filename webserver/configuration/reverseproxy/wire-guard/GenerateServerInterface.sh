#!/bin/sh
#: Name:        GenerateServerInterface.sh
#: Purpose:     This will generate the wireguard server interface for this reverse proxy machine.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       GenerateServerInterface.sh [options]
#:              GenerateServerInterface.sh [-h|--help]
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
postup_script="/etc/wireguard/postup.sh"
postup_script_2="${HOME}/webserver/configuration/reverseproxy/wire-guard/postup.sh"
postdown_script="/etc/wireguard/postdown.sh"
postdown_script_2="${HOME}/webserver/configuration/reverseproxy/wire-guard/postdown.sh"

export HOME="$(cat /home/homedir.dat)"
SSH_PORT="$("${extract_config_value_script}" 'SSHPORT')"
WEBSITE_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"
wireguard_port="$((SSH_PORT + 1))"

if [ ! -f "${postup_script}" ] && [ -f "${postup_script_2}" ]
then
	"${CP}" "${postup_script_2}" /etc/wireguard
	"${SED}" -i "s/XXXXWG_PORTXXXX/${wireguard_port}/g" "${postup_script}"
	"${CHMOD}" 750 "${postup_script}"
fi

if [ ! -f "${postdown_script}" ]  && [ -f "${postdown_script_2}" ]
then
	"${CP}" "${postdown_script_2}" /etc/wireguard
	"${SED}" -i "s/XXXXWG_PORTXXXX/${wireguard_port}/g" "${postdown_script}"
	"${CHMOD}" 750 "${postdown_script}"
fi

if [ ! -d ${HOME}/runtime/wire-guard/server ]
then
	"${MKDIR}" -p ${HOME}/runtime/wire-guard/server
fi

if [ ! -f /etc/wireguard/wg0.conf ]
then
	if [ ! -f ${HOME}/runtime/wire-guard/server/server_private.key ]
	then
		umask 077
		"${WG}" genkey > ${HOME}/runtime/wire-guard/server/server_private.key
		"${CHMOD}" 600 ${HOME}/runtime/wire-guard/server/server_private.key
		"${CAT}" ${HOME}/runtime//wire-guard/server/server_private.key | "${WG}" pubkey > ${HOME}/runtime/wire-guard/server/server_public.key

		server_private_key="$(${CAT} ${HOME}/runtime/wire-guard/server/server_private.key)"
		server_public_key="$(${CAT} ${HOME}/runtime/wire-guard/server/server_public.key)"

		"${ECHO}" "[Interface]
		PrivateKey = ${server_private_key}
		Address = 10.$("${HOSTNAME}" | "${AWK}" -F'-' '{print $2}').0.1/32
		MTU = 1380
		ListenPort = ${wireguard_port}
		SaveConfig = false
		PostUp = "${postup_script}"
		PostDown = "${postdown_script}"" > /etc/wireguard/wg0.conf

		# Write the wireguard wg0.conf to the datastore with reverse proxy number in it and check for it when a machine first boots. If there is a wg0 available for
		# reverse proxy 1 or reverse proxy 2 then download the wg0 file to the reverse proxy with the same index and restart wireguard
		# Send an email telling the user that the endpoint IP address has changed (maybe record the original IP address in the datastore)
	fi
fi
