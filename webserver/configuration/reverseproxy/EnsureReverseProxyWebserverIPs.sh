#!/bin/sh
#: Name:        EnsureReverseProxyWebserverIPs.sh
#: Purpose:     Reconciles /etc/{apache2,nginx,lighttpd}/snippets/upstream-webservers.conf by
#:              pruning de-registered or unhealthy backend webservers and adding newly healthy ones.
#: Author:      Peter Winter
#: Date:        01/01/2027
#: Version:     2.1
#:
#: Usage:       EnsureReverseProxyWebserverIPs.sh [options]
#:              EnsureReverseProxyWebserverIPs.sh [-h|--help]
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
add_new_ip_to_reverse_proxy_ip_list_script="${HOME}/webserver/configuration/reverseproxy/AddNewIPToReverseProxyIPList.sh"
reload_webserver_script="${HOME}/webserver/ReloadWebserver.sh"

APACHE_UPSTREAM="/etc/apache2/snippets/upstream-webservers.conf"
NGINX_UPSTREAM="/etc/nginx/snippets/upstream-webservers.conf"
LIGHTTPD_UPSTREAM="/etc/lighttpd/snippets/upstream-webservers.conf"

raw_webserver_ips="$("${list_from_datastore_script}" "config" "webserverips/*" 2>/dev/null || true)"
valid_ips=""
for entry in ${raw_webserver_ips}
do
	ip_base="$(basename "${entry}")"
	[ -n "${ip_base}" ] && valid_ips="${valid_ips}${ip_base}
"
done

should_keep_ip() {
	TARGET_IP="$1"
	[ -n "${valid_ips}" ] || return 1
	"${PRINTF:-printf}" '%s' "${valid_ips}" | "${GREP:-grep}" -Fxq "${TARGET_IP}" || return 1

	HTTP_CODE="$("${CURL:-curl}" -k -s -o /dev/null -w '%{http_code}' -m 10 "https://${TARGET_IP}:443/index.php" 2>/dev/null || true)"
	case "${HTTP_CODE}" in
		200|301|302|303) return 0 ;;
		*)               return 1 ;;
	esac
}

webserver_ip_removed="no"

# 1. Apache upstream snippet
if [ -f "${APACHE_UPSTREAM}" ]
then
	active_apache_ips="$("${GREP:-grep}" 'BalancerMember' "${APACHE_UPSTREAM}" 2>/dev/null | "${AWK:-awk}" -F'/' '{print $NF}' | "${AWK:-awk}" -F':' '{print $1}' || true)"
	for ip in ${active_apache_ips}
	do
		if ! should_keep_ip "${ip}"
		then
			"${SED:-sed}" -i "\|https://${ip}:443|d" "${APACHE_UPSTREAM}"
			webserver_ip_removed="yes"
		fi
	done
fi

# 2. Nginx upstream snippet
if [ -f "${NGINX_UPSTREAM}" ]
then
	active_nginx_ips="$("${GREP:-grep}" -E '^[[:space:]]*server[[:space:]]+' "${NGINX_UPSTREAM}" 2>/dev/null | "${GREP:-grep}" -v '127\.0\.0\.1:443 down' | "${AWK:-awk}" '{print $2}' | "${AWK:-awk}" -F':' '{print $1}' || true)"
	for ip in ${active_nginx_ips}
	do
		if ! should_keep_ip "${ip}"
		then
			"${SED:-sed}" -i "\|server ${ip}:443|d" "${NGINX_UPSTREAM}"
			webserver_ip_removed="yes"
		fi
	done

	if [ ! -s "${NGINX_UPSTREAM}" ]
	then
		"${PRINTF:-printf}" '    server 127.0.0.1:443 down;\n' > "${NGINX_UPSTREAM}"
	fi
fi

# 3. Lighttpd upstream snippet
if [ -f "${LIGHTTPD_UPSTREAM}" ]
then
	active_local_ips="$("${GREP:-grep}" '"host"' "${LIGHTTPD_UPSTREAM}" | "${AWK:-awk}" -F'"' '{print $4}' | "${GREP:-grep}" -vx '127\.0\.0\.1' || true)"
	for local_ip in ${active_local_ips}
	do
		real_ip="10.${local_ip#*.}"
		if ! is_ip_active "${real_ip}" # (use ! should_keep_ip "${real_ip}" in EnsureReverseProxyWebserverIPs.sh)
		then
			"${SED:-sed}" -i "\|\"${local_ip}\"|d" "${LIGHTTPD_UPSTREAM}"
			"${SED:-sed}" -i "/^\[ws-${real_ip}\]/,/^connect =/d" /etc/stunnel/lighttpd-upstreams.conf
			"${HOME}/utilities/processing/RunServiceCommand.sh" stunnel@lighttpd-upstreams restart >/dev/null 2>&1 || true
			updated="1"
		fi
	done
	"${GREP:-grep}" -q '"host"' "${LIGHTTPD_UPSTREAM}" || "${PRINTF:-printf}" 'proxy.server = ( "" => (\n        ( "host" => "127.0.0.1", "port" => 65535 ),\n) )\n' > "${LIGHTTPD_UPSTREAM}"
fi



# 3. Lighttpd upstream snippet
#if [ -f "${LIGHTTPD_UPSTREAM}" ]
#then
#	active_lighttpd_ips="$("${GREP:-grep}" '"host"' "${LIGHTTPD_UPSTREAM}" 2>/dev/null | "${AWK:-awk}" -F'"' '{print $4}' | "${GREP:-grep}" -vx '127\.0\.0\.1' || true)"
#	lighttpd_changed="0"
#	kept_lighttpd_ips=""
#	for ip in ${active_lighttpd_ips}
#	do
#		if should_keep_ip "${ip}"
#		then
#			kept_lighttpd_ips="${kept_lighttpd_ips}${ip} "
#		else
#			lighttpd_changed="1"
#			webserver_ip_removed="yes"
#		fi
#	done
#
#	if [ "${lighttpd_changed}" = "1" ]
#	then
#		{
#			"${PRINTF:-printf}" 'proxy.server = ( "" => (\n'
#			if [ -n "${kept_lighttpd_ips}" ]
#			then
#				for ip in ${kept_lighttpd_ips}
#				do
#					"${PRINTF:-printf}" '        ( "host" => "%s", "port" => 443, "ssl.engine" => "enable", "ssl.verify" => "disable" ),\n' "${ip}"
#				done
#			else
#				"${PRINTF:-printf}" '        ( "host" => "127.0.0.1", "port" => 443, "ssl.engine" => "enable", "ssl.verify" => "disable" ),\n'
#			fi
#			"${PRINTF:-printf}" ') )\n'
#		} > "${LIGHTTPD_UPSTREAM}"
#	fi
#fi
#
"${add_new_ip_to_reverse_proxy_ip_list_script}"

if [ "${webserver_ip_removed}" = "yes" ]
then
	"${reload_webserver_script}"
fi



