#!/bin/sh
#: Name:        GenerateClientInterfaceAndPeer.sh
#: Purpose:     This will generate the client interface and peer which can be used to connect to the current
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       GenerateClientInterfaceAndPeer.sh [options]
#:              GenerateClientInterfaceAndPeer.sh [-h|--help]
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
get_public_ip_script="${HOME}/utilities/processing/GetPublicIP.sh"
sync_to_datastore_script="${HOME}/services/datastore/operations/SyncToDatastore.sh"

export HOME="$(cat /home/homedir.dat)"

if [ ! -f ${HOME}/runtime/REVERSEPROXY_READY ]
then
	exit
fi

if [ ! -d ${HOME}/logs/wire-guard ]
then
	"${MKDIR}" -p ${HOME}/logs/wire-guard
fi

exec 1>>${HOME}/logs/wire-guard/client-peers.out
exec 2>>${HOME}/logs/wire-guard/client-peers.err

SSH_PORT="$("${extract_config_value_script}" 'SSHPORT')"
wireguard_port="$((SSH_PORT + 1))"

endpoint="$("${get_public_ip_script}")"

if [ -f ${HOME}/runtime/wire-guard/emails/processing/to_process_authentication_emails.dat.client ]
then
	processing_new_email="0"
	for email_address in $("${CAT}" ${HOME}/runtime/wire-guard/emails/processing/to_process_authentication_emails.dat.client)
	do
		processing_new_email="1"

		if [ ! -d ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address} ]
		then
			"${MKDIR}" -p ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}
		fi

		if [ ! -f ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_peer.conf ]
		then
			"${TOUCH}" /etc/wireguard/wg0.conf
			client_no="$(${GREP} "Peer" /etc/wireguard/wg0.conf | ${WC} -l)"
			client_no="$((client_no + 1))"

			if [ -f ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_private.key ]
			then
				client_private_key="$(${CAT} ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_private.key)"
			fi

			if [ "${client_private_key}" = "" ]
			then
				exit
			fi

			if [ -f ${HOME}/runtime/wire-guard/server/server_public.key ]
			then
				server_public_key="$(${CAT} ${HOME}/runtime/wire-guard/server/server_public.key)"
			fi

			if [ "${server_public_key}" = "" ]
			then
				exit
			fi

			if [ -f ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/preshared.key ]
			then
				preshared_key="$(${CAT} ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/preshared.key)"
			fi

			if [ "${preshared_key}" = "" ]
			then
				exit
			fi

			twenty_four="$((client_no / 255))"
			iteration1="$(${EXPR} ${twenty_four} \* 255)"
			thirty_two="$((client_no - iteration1))"
			sixteen1="$((twenty_four / 255))"
			sixteen="$(${HOSTNAME} | ${AWK} -F'-' '{print $2}')"
			iteration2="$(${EXPR} ${sixteen1} \* 255)"
			twenty_four="$((twenty_four - iteration2))"

			"${ECHO}" "[Interface]
			PrivateKey = ${client_private_key}
			Address = 10.$("${HOSTNAME}" | "${AWK}" -F'-' '{print $2}').0.${client_no}/32
			MTU = 1380
			DNS = 1.1.1.1, 1.0.0.1" > ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_interface.conf

			"${ECHO}" "[Peer]
			PublicKey = ${server_public_key}
			PresharedKey = ${preshared_key}
			Endpoint = ${endpoint}:${wireguard_port}
			AllowedIPs =  10.$("${HOSTNAME}" | "${AWK}" -F'-' '{print $2}').0.0/16, 10.$("${HOSTNAME}" | "${AWK}" -F'-' '{print $2}').0.${client_no}/32
			PersistentKeepalive = 25" > ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/client_peer.conf

			current_epoch_date="$(${DATE} +%s)"
			"${TOUCH}" ${HOME}/runtime/wire-guard/client/${endpoint}/${email_address}/CLIENT_INTERFACE_GENERATED
			"${SED}" -i "/^${email_address}$/d" ${HOME}/runtime/wire-guard/emails/processing/to_process_authentication_emails.dat.client
		fi
		#Write the QR code to the wireguard datastore and download it to the webroot of the authenticator and then send an email from this machine
		#with a link to the QR code on the webroot of the authenticator
	done

	if [ "${processing_new_email}" = "1" ]
	then
		"${sync_to_datastore_script}" "wire-guard" "${HOME}/runtime/wire-guard/client/" "distributed"
	fi
fi
