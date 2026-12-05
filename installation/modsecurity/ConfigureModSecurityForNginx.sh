#!/bin/sh
#: Name:        ConfigureModSecurityForNginx.sh
#: Purpose:     Compiles and configures ModSecurity v3 and OWASP Core Rule Set for Nginx.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       ConfigureModSecurityForNginx.sh
#:              ConfigureModSecurityForNginx.sh [-h|--help]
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

cd /opt

"${clone_repository_script}" "owasp-modsecurity" "v3/master" "/opt" "github" "ModSecurity"

cd ModSecurity/
"${GIT}" submodule init
"${GIT}" submodule update
/bin/sh build.sh
./configure --with-pcre2
"${MAKE}"
"${MAKE}" install

cd /opt
"${clone_repository_script}" "github" "" "owasp-modsecurity" "ModSecurity-nginx"
"${clone_repository_script}" "owasp-modsecurity" "master" "/opt" "github" "ModSecurity-nginx"
"${RM}" -rf /usr/share/modsecurity-crs
"${clone_repository_script}" "coreruleset" "main" "/opt" "github" "coreruleset"
"${MV}" /opt/coreruleset /usr/local/modsecurity-crs
"${MV}" /usr/local/modsecurity-crs/crs-setup.conf.example /usr/local/modsecurity-crs/crs-setup.conf
"${MV}" /usr/local/modsecurity-crs/rules/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf.example /usr/local/modsecurity-crs/rules/REQUEST-900-EXCLUSION-RULES-BEFORE-CRS.conf
"${MKDIR}" -p /etc/nginx/modsec
"${CP}" /opt/ModSecurity/unicode.mapping /etc/nginx/modsec
"${CP}" /opt/ModSecurity/modsecurity.conf-recommended /etc/nginx/modsec
"${CP}" /etc/nginx/modsec/modsecurity.conf-recommended /etc/nginx/modsec/modsecurity.conf

"${SED}" -i 's/^SecRuleEngine.*/SecRuleEngine On/' /etc/nginx/modsec/modsecurity.conf
"${SED}" -i 's/^SecResponseBodyAccess.*/SecResponseBodyAccess Off/' /etc/nginx/modsec/modsecurity.conf
"${SED}" -i 's/^SecRequestBodyLimit.*/SecRequestBodyLimit 74448896/' /etc/nginx/modsec/modsecurity.conf

"${ECHO}" "Include /etc/nginx/modsec/modsecurity.conf" > /etc/nginx/modsec/main.conf
"${ECHO}" "Include /usr/local/modsecurity-crs/crs-setup.conf" >> /etc/nginx/modsec/main.conf
"${ECHO}" "Include /usr/local/modsecurity-crs/rules/*.conf" >> /etc/nginx/modsec/main.conf

#"${RM}" /usr/local/modsecurity-crs/rules/RESPONSE-959-BLOCKING-EVALUATION.conf
