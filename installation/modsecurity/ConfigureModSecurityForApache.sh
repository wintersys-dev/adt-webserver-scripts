#!/bin/sh
#: Name:        ConfigureModSecurityForApache.sh
#: Purpose:     Wintersys Agile Deployment Toolkit script (ConfigureModSecurityForApache.sh).
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureModSecurityForApache.sh [options]
#:              ConfigureModSecurityForApache.sh [-h|--help]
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

clone_repository_script="${HOME}/services/git/CloneRepository.sh"

if [ -f /usr/sbin/a2enmod ]
then
	if [ ! -d /etc/apache2/mods-enabled ]
	then
		"${MKDIR}" -p /etc/apache2/mods-enabled
	fi

	"${A2ENMOD}" security2
fi

"${CP}" /etc/modsecurity/modsecurity.conf-recommended /etc/modsecurity/modsecurity.conf

"${SED}" -i 's/^SecRuleEngine.*/SecRuleEngine On/' /etc/modsecurity/modsecurity.conf
"${SED}" -i 's/^SecResponseBodyAccess.*/SecResponseBodyAccess Off/' /etc/modsecurity/modsecurity.conf
"${SED}" -i 's/^SecRequestBodyLimit.*/SecRequestBodyLimit 74448896/' /etc/modsecurity/modsecurity.conf

cd /opt

"${clone_repository_script}" "coreruleset" "main" "/opt" "github" "coreruleset"

cd coreruleset/

${MV} crs-setup.conf.example /etc/modsecurity/crs-setup.conf

${MV} rules/ /etc/modsecurity/

if [ -f /etc/apache2/mods-available/security2.conf ]
then
	"${SED}" -i "s/IncludeOptional/#IncludeOptional/g" /etc/apache2/mods-available/security2.conf
	#  /bin/echo "IncludeOptional /etc/modsecurity/*.conf" >> /etc/apache2/mods-available/security2.conf
	#  /bin/echo "Include /etc/modsecurity/rules/*.conf" >> /etc/apache2/mods-available/security2.conf
fi

if [ -f /etc/apache2/modules.conf ] && [ -f /usr/lib/apache2/modules/mod_security2.so ]
then
	"${ECHO}" "LoadModule unique_id_module /usr/lib/apache2/modules/mod_unique_id.so" >> /etc/apache2/modules.conf
	"${ECHO}" "LoadModule security2_module /usr/lib/apache2/modules/mod_security2.so" >> /etc/apache2/modules.conf
	"${ECHO}" "LoadModule lbmethod_byrequests_module /usr/lib/apache2/modules/mod_lbmethod_byrequests.so" >> /etc/apache2/modules.conf
	"${ECHO}" "LoadModule proxy_balancer_module /usr/local/apache2/modules/mod_proxy_balancer.so" >> /etc/apache2/modules.conf
	"${ECHO}" "LoadModule slotmem_shm_module /usr/local/apache2/modules/mod_slotmem_shm.so" >> /etc/apache2/modules.conf
fi
