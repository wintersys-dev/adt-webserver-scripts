#!/bin/sh
#: Name:        PurgeApache.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (PurgeApache.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       PurgeApache.sh [options]
#:              PurgeApache.sh [-h|--help]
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

run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"

if command -v apache2 >/dev/null 2>&1 || [ -x /usr/sbin/apache2 ] || [ -x /usr/local/apache2/bin/httpd ]
then
        "${run_service_command_script}" apache2 stop
        "${run_service_command_script}" apache2 disable
        "${APT_GET}" -o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y remove --purge apache2
        "${APT_GET}" -o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y remove --purge apache2-utils
        "${APT_GET}" -o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y remove --purge apache2-bin
        "${APT_GET}" -o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y autoremove --purge
        "${APT_GET}" -o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y autoclean

        "${RM}" -rf /etc/apache2
        "${RM}" -rf /etc/init.d/apache2
        "${RM}" -rf "${APACHE2}"
        "${RM}" -rf /var/lib/apache2
        "${RM}" -rf /usr/lib/apache2
        "${RM}" -rf /var/log/apache2
fi
