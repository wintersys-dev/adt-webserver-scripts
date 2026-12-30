#!/bin/sh
#: Name:        InstallWPCLI.sh
#: Purpose:     This script will install wpcli
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallWPCLI.sh [options]
#:              InstallWPCLI.sh [-h|--help]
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

HOME="$(cat /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
#install_wpcli_script="${HOME}/runtime/installedsoftware/InstallWPCLI.sh"

if [ "${1}" != "" ]
then
	buildos="${1}"
fi

if [ "${buildos}" = "" ]
then
	BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"
else
	BUILDOS="${buildos}"
fi

#${HOME}/installation/InstallGnuPG.sh

count="0"
while [ ! -x /usr/local/bin/wp ] && [ "${count}" -lt "5" ]
do
	if [ "${BUILDOS}" = "ubuntu" ]
	then
		"${CURL}" -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
		"${CURL}" -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar.asc
		"${CURL}" -L https://raw.githubusercontent.com/wp-cli/builds/gh-pages/wp-cli.pgp | "${GPG}" --import
		"${GPG}" --verify wp-cli.phar.asc wp-cli.phar
		"${CHMOD}" +x wp-cli.phar
		"${MV}" wp-cli.phar /usr/local/bin/wp
		"${RM}" wp-cli.phar.asc

		# Verify installation
		/usr/local/bin/wp --info
	fi

	if [ "${BUILDOS}" = "debian" ]
	then
		"${CURL}" -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar
		"${CURL}" -O https://raw.githubusercontent.com/wp-cli/builds/gh-pages/phar/wp-cli.phar.asc
		"${CURL}" -L https://raw.githubusercontent.com/wp-cli/builds/gh-pages/wp-cli.pgp | "${GPG}" --import
		"${GPG}" --verify wp-cli.phar.asc wp-cli.phar
		"${CHMOD}" +x wp-cli.phar
		"${MV}" wp-cli.phar /usr/local/bin/wp
		"${RM}" wp-cli.phar.asc

		# Verify installation
		/usr/local/bin/wp --info
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/local/bin/wp ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR wp-cli" "I believe that wp-cli hasn't installed correctly, please investigate" "ERROR"
#else
#	"${TOUCH}" "${install_wpcli_script}"
fi
