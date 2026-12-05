#!/bin/sh
#: Name:        InstallComposer.sh
#: Purpose:     This script will install composer
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallComposer.sh [options]
#:              InstallComposer.sh [-h|--help]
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
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
nala_wrapper_script="${HOME}/installation/nala_wrapper.sh"
aptitude_wrapper_script="${HOME}/installation/aptitude_wrapper.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
install_composer_script="${HOME}/runtime/installedsoftware/InstallComposer.sh"

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"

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

manager=""
options=""
tail_options=""
if [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "apt" ]
then
	manager="${APT}"
	options="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "apt-get" ]
then
	manager="${APT_GET}"
	options="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "nala" ]
then
	manager="${nala_wrapper_script}"
	tail_options="-y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "aptitude" ]
then
	manager="${aptitude_wrapper_script}"
	options="-y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold'"
fi

export DEBIAN_FRONTEND=noninteractive
update_command="${manager} ${options} update "
install_command="${manager} ${options} install "

count="0"
while [ ! -x /usr/local/bin/composer ] && [ "${count}" -lt "5" ]
do
	if [ "${manager}" != "" ]
	then
		if [ "${BUILDOS}" = "ubuntu" ]
		then
			"${run_service_command_script}" cron stop
			eval ${update_command}
			eval ${install_command} php${PHP_VERSION}-cli unzip	${tail_options}
			cd ~
			"${CURL}" -sS https://getcomposer.org/installer -o /opt/composer-setup.php
			HASH=$("${CURL}" -sS https://composer.github.io/installer.sig)
			"${PHP}" -r "if (hash_file('SHA384', '/opt/composer-setup.php') === '$HASH') { echo 'Installer verified'; } else { echo 'Installer corrupt'; unlink('composer-setup.php'); } echo PHP_EOL;"
			"${PHP}" /opt/composer-setup.php --install-dir=/usr/local/bin --filename=composer
			"${run_service_command_script}" cron start
		fi

		if [ "${BUILDOS}" = "debian" ]
		then
			"${run_service_command_script}" cron stop
			eval ${update_command}
			eval ${install_command} php${PHP_VERSION}-cli unzip ${tail_options}
			cd ~
			"${CURL}" -sS https://getcomposer.org/installer -o /opt/composer-setup.php
			HASH=$("${CURL}" -sS https://composer.github.io/installer.sig)
			"${PHP}" -r "if (hash_file('SHA384', '/opt/composer-setup.php') === '$HASH') { echo 'Installer verified'; } else { echo 'Installer corrupt'; unlink('composer-setup.php'); } echo PHP_EOL;"
			"${PHP}" /opt/composer-setup.php --install-dir=/usr/local/bin --filename=composer
			"${run_service_command_script}" cron start
		fi
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/local/bin/composer ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR COMPOSER" "I believe that composer hasn't installed correctly, please investigate" "ERROR"
else
	"${TOUCH}" "${install_composer_script}"
fi
