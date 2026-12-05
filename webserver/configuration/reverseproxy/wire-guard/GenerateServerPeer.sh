#!/bin/sh
#: Name:        GenerateServerPeer.sh
#: Purpose:     This will generate the wireguard server peer and reload it for this reverse proxy machine.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       GenerateServerPeer.sh [options]
#:              GenerateServerPeer.sh [-h|--help]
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

get_public_ip_script="${HOME}/utilities/processing/GetPublicIP.sh"
extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"

export HOME="$(cat /home/homedir.dat)"

if [ ! -f ${HOME}/runtime/REVERSEPROXY_READY ]
then
	exit
fi

if [ ! -d ${HOME}/logs/wire-guard ]
then
	"${MKDIR}" -p ${HOME}/logs/wire-guard
fi

exec 1>>${HOME}/logs/wire-guard/server-peers.out
exec 2>>${HOME}/logs/wire-guard/server-peers.err

if [ ! -d ${HOME}/runtime/wire-guard/emails/processing ]
then
	"${MKDIR}" -p ${HOME}/runtime/wire-guard/emails/processing
fi

endpoint="$("${get_public_ip_script}")"
WEBSITE_URL="$("${extract_config_value_script}" 'AUTHSERVERURL')"

if [ -f ${HOME}/runtime/wire-guard/emails/processing/to_process_authentication_emails.dat ]
then
	for email_address in $("${CAT}" ${HOME}/runtime/wire-guard/emails/processing/to_process_authentication_emails.dat)
	do
		if [ ! -f ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_public.key} ]
		then
			if [ ! -d ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address} ]
			then
				"${MKDIR}" -p ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}
			fi

			if [ ! -f ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_private.key ]
			then
				umask 077
				"${WG}" genkey > ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_private.key
				"${CAT}" ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_private.key | "${WG}" pubkey > ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_public.key
			fi

			# Get the keys and server info
			new_client_private_key="$(${CAT} ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_private.key)"
			new_client_public_key="$(${CAT} ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_public.key)"
			server_public_key="$(${CAT} ${HOME}/runtime/wire-guard/server/server_public.key)"

			"${TOUCH}" /etc/wireguard/wg0.conf
			client_no="$(${GREP} "Peer" /etc/wireguard/wg0.conf | ${WC} -l)"
			client_no="$((client_no + 2))"

			twenty_four="$((client_no / 255))"
			iteration1="$(${EXPR} ${twenty_four} \* 255)"
			thirty_two="$((client_no - iteration1))"
			sixteen1="$((twenty_four / 255))"
			sixteen="$(${HOSTNAME} | ${AWK} -F'-' '{print $2}')"
			iteration2="$(${EXPR} ${sixteen1} \* 255)"
			twenty_four="$((twenty_four - iteration2))"

			if [ ! -f ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/preshared.key ]
			then
				"${WG}" genpsk > ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/preshared.key
			fi

			preshared_key="$(${CAT} ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/preshared.key)"

			# Add peer to server config
			"${ECHO}" "[Peer]
			PublicKey = ${new_client_public_key}
			AllowedIPs = 10.${sixteen}.${twenty_four}.${thirty_two}/32
			PresharedKey = ${preshared_key}" >> /etc/wireguard/wg0.conf

			"${TOUCH}" ${HOME}/runtime/wire-guard/WG_RELOAD

			if [ "$(${GREP} ${email_address} ${HOME}/runtime/wire-guard/emails/processing/processed_authentication_emails.dat)" = "" ]
			then
				"${ECHO}" "${email_address}" >> ${HOME}/runtime/wire-guard/emails/processing/processed_authentication_emails.dat
				"${ECHO}" "${email_address}" >> ${HOME}/runtime/wire-guard/emails/processing/to_process_authentication_emails.dat.client
			fi
		fi
	done

	if [ -f ${HOME}/runtime/wire-guard/WG_RELOAD ]
	then
		"${WG_QUICK}" down wg0
		"${WG_QUICK}" up wg0
		"${RM}" ${HOME}/runtime/wire-guard/WG_RELOAD
	fi

fi
