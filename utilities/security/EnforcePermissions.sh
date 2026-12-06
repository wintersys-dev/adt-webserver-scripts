#!/bin/sh
#: Name:        EnforcePermissions.sh
#: Purpose:     Enforces hardened ownership and permissions across the toolkit home
#:              directory and application webroot based on mutability state.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       EnforcePermissions.sh [core-only|webroot-only]
#:              EnforcePermissions.sh [-h|--help]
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
if [ ! -r /home/homedir.dat ]
then
	"${ECHO}" "Error: /home/homedir.dat missing" >&2
	exit 1
fi


HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

export HOME

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"


SERVER_USER="$(${LS} -d /home/X*X | ${AWK} -F'/' '{print $NF}')"
APPLICATION="$("${extract_config_value_script}" 'APPLICATION')"
mode="${1}"

if [ "${mode}" != "webroot-only" ]
then
	"${FIND}" "${HOME}" -type d -exec "${CHMOD}" 755 {} +
	"${FIND}" "${HOME}" -type f -exec "${CHMOD}" 750 {} +
	"${FIND}" "${HOME}" -type d -exec "${CHOWN}" "${SERVER_USER}:root" {} +
	"${FIND}" "${HOME}" -type f -exec "${CHOWN}" "${SERVER_USER}:root" {} +

	if [ -f "${HOME}/.bashrc" ]
	then
		"${CHMOD}" 644 "${HOME}/.bashrc"
		"${CHOWN}" "${SERVER_USER}:root" "${HOME}/.bashrc"
	fi

	if [ -f "${HOME}/runtime/webserver_configuration_settings.dat" ]
	then
		"${CHMOD}" 660 "${HOME}/runtime/webserver_configuration_settings.dat"
	fi

	if [ -f "${HOME}/runtime/software.dat" ]
	then
		"${CHMOD}" 660 "${HOME}/runtime/software.dat"
	fi

	"${CHOWN}" -R "${SERVER_USER}:${SERVER_USER}" "${HOME}/.ssh"
	"${CHMOD}" 700 "${HOME}/.ssh"
	"${CHMOD}" 600 "${HOME}/.ssh/id_"* 2>/dev/null || true
	"${CHMOD}" 600 "${HOME}/.ssh/authorized_keys" 2>/dev/null || true
	"${CHMOD}" 644 "${HOME}/.ssh/"*.pub 2>/dev/null || true
	"${CHMOD}" go-w "${HOME}"
fi

if [ "${mode}" != "core-only" ]
then
	dir_perms="550"
	file_perms="440"
	owner_perms="root:www-data"
	config_perms="440"

	if [ -f "${HOME}/runtime/IMMUTABLE-WEBROOT-ON" ]
	then
		dir_perms="550"
		file_perms="440"
		owner_perms="root:www-data"
		config_perms="440"
	elif [ -f "${HOME}/runtime/MUTABLE-WEBROOT-ON" ]
	then
		dir_perms="770"
		file_perms="660"
		owner_perms="www-data:www-data"
		config_perms="600"
	fi

	config_file="$(${GREP} "^CONFIG_FILE:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
	if [ -n "${config_file}" ] && [ -f "${config_file}" ]
	then
		"${CHMOD}" "${config_perms}" "${config_file}"
	fi

	webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
	if [ -z "${webroot_directory}" ]
	then
		webroot_directory="/var/www/html/${APPLICATION}"
	fi

	if [ -d "${webroot_directory}" ]
	then
		"${CHOWN}" -R "${owner_perms}" "${webroot_directory}"
		"${FIND}" "${webroot_directory}" -type d -exec "${CHMOD}" "0${dir_perms}" {} + &
		"${FIND}" "${webroot_directory}" -type f -exec "${CHMOD}" "0${file_perms}" {} + &
		wait
	fi

	[ -d "${HOME}/ssl" ] && "${CHOWN}" -R www-data:www-data "${HOME}/ssl"

	if [ -f "${webroot_directory}/adt-probe.php" ]
	then
		"${CHMOD}" 440 "${webroot_directory}/adt-probe.php"
	fi

	if [ -f "${HOME}/runtime/DBaaS_CERT" ]
	then
		"${CHOWN}" www-data:www-data "${HOME}/runtime/DBaaS_CERT"
	fi
fi

exit 0
