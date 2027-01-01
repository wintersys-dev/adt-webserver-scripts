#!/bin/sh
#: Name:        AddNewIPToReverseProxyIPList.sh
#: Purpose:     Adds healthy backend webserver IPs from the config datastore into
#:              /etc/{apache2,nginx,lighttpd}/snippets/upstream-webservers.conf and reloads the proxy.
#: Author:      Peter Winter
#: Date:        01/01/2027
#: Version:     2.1
#:
#: Usage:       AddNewIPToReverseProxyIPList.sh [options]
#:              AddNewIPToReverseProxyIPList.sh [-h|--help]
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
set -eu

if [ -r /home/homedir.dat ]
then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]
then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

list_from_datastore_script="${HOME}/services/datastore/config/wrapper/ListFromDatastore.sh"
reload_webserver_script="${HOME}/webserver/ReloadWebserver.sh"

APACHE_UPSTREAM="/etc/apache2/snippets/upstream-webservers.conf"
NGINX_UPSTREAM="/etc/nginx/snippets/upstream-webservers.conf"
LIGHTTPD_UPSTREAM="/etc/lighttpd/snippets/upstream-webservers.conf"

webserver_ips="$("${list_from_datastore_script}" "config" "webserverips/*" 2>/dev/null || true)"
updated="0"

is_webserver_healthy() {
	TARGET_IP="$1"
	BEING_BUILT="$("${list_from_datastore_script}" "config" "beingbuiltips/${TARGET_IP}" 2>/dev/null || true)"
	[ -z "${BEING_BUILT}" ] || return 1

	HTTP_CODE="$("${CURL:-curl}" -k -s -o /dev/null -w '%{http_code}' -m 3 "https://${TARGET_IP}:443/index.php" 2>/dev/null || true)"
	case "${HTTP_CODE}" in
		200|301|302|303) return 0 ;;
		*)               return 1 ;;
	esac
}

for webserver_ip in ${webserver_ips}
do
	webserver_ip="$(basename "${webserver_ip}")"
	[ -n "${webserver_ip}" ] || continue

	# 1. Apache upstream snippet
	if [ -f "${APACHE_UPSTREAM}" ] && ! "${GREP:-grep}" -Fq "${webserver_ip}" "${APACHE_UPSTREAM}"
	then
		if is_webserver_healthy "${webserver_ip}"
		then
			node_no="$("${GREP:-grep}" -c "BalancerMember" "${APACHE_UPSTREAM}" 2>/dev/null || true)"
			node_no=$((node_no + 1))
			"${PRINTF:-printf}" '    BalancerMember "https://%s:443" route=%s\n' "${webserver_ip}" "${node_no}" >> "${APACHE_UPSTREAM}"
			updated="1"
		fi
	fi

	# 2. Nginx upstream snippet
	if [ -f "${NGINX_UPSTREAM}" ] && ! "${GREP:-grep}" -Fq "${webserver_ip}" "${NGINX_UPSTREAM}"
	then
		if is_webserver_healthy "${webserver_ip}"
		then
			"${SED:-sed}" -i '/server 127\.0\.0\.1:443 down;/d' "${NGINX_UPSTREAM}"
			"${PRINTF:-printf}" '    server %s:443 max_fails=3 fail_timeout=30s;\n' "${webserver_ip}" >> "${NGINX_UPSTREAM}"
			updated="1"
		fi
	fi

	# 3. Lighttpd upstream snippet (via 127.x.y.z:8443 stunnel loopback)
	if [ -f "${LIGHTTPD_UPSTREAM}" ]
	then
		local_ip="127.${webserver_ip#*.}"
		if ! "${GREP:-grep}" -Fq "\"${local_ip}\"" "${LIGHTTPD_UPSTREAM}" && is_webserver_healthy "${webserver_ip}"
		then
			"${SED:-sed}" -i '/"127\.0\.0\.1"/d' "${LIGHTTPD_UPSTREAM}"
			"${SED:-sed}" -i "/proxy\.server/a\\        ( \"host\" => \"${local_ip}\", \"port\" => 8443 )," "${LIGHTTPD_UPSTREAM}"
			"${PRINTF:-printf}" '\n[ws-%s]\nclient = yes\naccept = %s:8443\nconnect = %s:443\n' "${webserver_ip}" "${local_ip}" "${webserver_ip}" >> /etc/stunnel/lighttpd-upstreams.conf
			"${HOME}/utilities/processing/RunServiceCommand.sh" stunnel@lighttpd-upstreams restart >/dev/null 2>&1 || true
			updated="1"
		fi
	fi



	# 3. Lighttpd upstream snippet
	#if [ -f "${LIGHTTPD_UPSTREAM}" ] && ! "${GREP:-grep}" -Fq "\"${webserver_ip}\"" "${LIGHTTPD_UPSTREAM}"
	#then
#		if is_webserver_healthy "${webserver_ip}"#
	#	then
	#		existing_lighttpd_ips="$("${GREP:-grep}" '"host"' "${LIGHTTPD_UPSTREAM}" 2>/dev/null | "${AWK:-awk}" -F'"' '{print $4}' | "${GREP:-grep}" -vx '127\.0\.0\.1' || true)"
	#		{
	#			"${PRINTF:-printf}" 'proxy.server = ( "" => (\n'
	#			for ip in ${existing_lighttpd_ips} "${webserver_ip}"
	#			do
	#				[ -n "${ip}" ] || continue
	#				"${PRINTF:-printf}" '        ( "host" => "%s", "port" => 443, "ssl.engine" => "enable", "ssl.verify" => "disable" ),\n' "${ip}"
	#			done
	#			"${PRINTF:-printf}" ') )\n'
	#		} > "${LIGHTTPD_UPSTREAM}"
	#		updated="1"
	#	fi
	#fi
done

if [ "${updated}" = "1" ]
then
	"${reload_webserver_script}"
fi



