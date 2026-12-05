#!/bin/sh
#: Name:        InstallApache.sh
#: Purpose:     This script will install the apache webserver
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallApache.sh [options]
#:              InstallApache.sh [-h|--help]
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
purge_apache_script="${HOME}/installation/PurgeApache.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
build_apache_from_source_script="${HOME}/installation/apache/BuildApacheFromSource.sh"
configure_mod_security_for_apache_script="${HOME}/installation/modsecurity/ConfigureModSecurityForApache.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
install_apache_script="${HOME}/runtime/installedsoftware/InstallApache.sh"

set -x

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

PHP_VERSION="$("${extract_config_value_script}" 'PHPVERSION')"
MOD_SECURITY="$("${extract_config_value_script}" 'MODSECURITY')"
NO_REVERSE_PROXIES="$("${extract_config_value_script}" 'NOREVERSEPROXIES')"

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
install_command="${manager} ${options} install "

cloud_init="0"
if [ "$("${extract_build_style_values_script}" "APACHE" | ${GREP} ':cloud-init')" = "" ]
then
	"${purge_apache_script}"
else
	cloud_init="1"
fi

count="0"
while ( [ ! -f /usr/sbin/apache2 ] || [ "${cloud_init}" = "1" ] ) && [ "${count}" -lt "5" ]
do
	if [ "${manager}" != "" ]
	then
		if [ "${BUILDOS}" = "ubuntu" ]
		then
			if [ "$(${HOSTNAME} | ${GREP} '\-auth-')" != "" ]
			then
				eval ${install_command} apache2-utils ${tail_options}
			fi
			if [ "$("${check_build_style_script}" 'APACHE:source')" = "1" ]
			then
				if [ ! -f /etc/apache2/BUILT_FROM_SOURCE ]
				then
					software_package_list="$("${extract_build_style_values_script}" "APACHE:software-packages" "stripped")"
					if [ "${software_package_list}" != "" ]
					then
						eval ${install_command} ${software_package_list} ${tail_options}
					fi
					"${build_apache_from_source_script}"  "Ubuntu"
				fi
			elif [ "$("${check_build_style_script}" 'APACHE:repo')" = "1" ]
			then
				eval ${install_command} apache2 ${tail_options}
			fi
			if [ "$("${check_build_style_script}" 'APACHE:repo')" = "1" ] || [ "$("${check_build_style_script}" 'APACHE:cloud-init')" = "1" ]
			then
				if [ "$(${HOSTNAME} | ${GREP} 'auth-')" != "" ]
				then
					modules_list="mpm_event ssl headers proxy_fcgi"
				elif [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ]
				then
					modules_list="proxy proxy_http headers ssl proxy_balancer lbmethod_byrequests slotmem_shm authz_core rewrite remoteip"
				elif [ "$(${HOSTNAME} | ${GREP} '^ws-')" != "" ]
				then
					modules_list="$("${extract_build_style_values_script}" "APACHE:modules-list" "stripped")"
				fi
				if [ "${modules_list}" != "" ]
				then
					for module in ${modules_list}
					do
						if [ "$(${ECHO} ${module} | ${GREP} 'mpm_')" != "" ]
						then
							"${A2DISMOD}" mpm_prefork
						fi
						"${A2ENMOD}" ${module}
						"${A2ENCONF}" ${module}
					done
				fi
				"${TOUCH}" /etc/apache2/BUILT_FROM_REPO
			fi

			if [ "${MOD_SECURITY}" = "1" ]
			then
				if ( [ "${NO_REVERSE_PROXIES}" = "0" ] || ( [ "${NO_REVERSE_PROXIES}" != "0" ] && [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ] ) ) || [ "$("${HOSTNAME}" | "${GREP}" '\-auth-')" != "" ]
				then
					${install_command} libapache2-mod-security2 ${tail_options}
					"${configure_mod_security_for_apache_script}"
				fi
			fi
		fi

		if [ "${BUILDOS}" = "debian" ]
		then
			if [ "$(${HOSTNAME} | ${GREP} '\-auth-')" != "" ]
			then
				eval ${install_command} apache2-utils ${tail_options}
			fi

			if [ "$("${check_build_style_script}" 'APACHE:source')" = "1" ]
			then
				if [ ! -f /etc/apache2/BUILT_FROM_SOURCE ]
				then
					"${purge_apache_script}"
					software_package_list="$("${extract_build_style_values_script}" "APACHE:software-packages" "stripped")"
					if [ "${software_package_list}" != "" ]
					then
						eval ${install_command} ${software_package_list} ${tail_options}
					fi
					"${build_apache_from_source_script}"  "Debian"
				fi
			elif [ "$("${check_build_style_script}" 'APACHE:repo')" = "1" ]
			then
				eval ${install_command} apache2 ${tail_options}
			fi
			if [ "$("${check_build_style_script}" 'APACHE:repo')" = "1" ] || [ "$("${check_build_style_script}" 'APACHE:cloud-init')" = "1" ]
			then
				if [ "$(${HOSTNAME} | ${GREP} 'auth-')" != "" ]
				then
					modules_list="mpm_event ssl headers proxy_fcgi"
				elif [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ]
				then
					modules_list="proxy proxy_http headers ssl proxy_balancer lbmethod_byrequests slotmem_shm authz_core rewrite remoteip"
				elif [ "$(${HOSTNAME} | ${GREP} '^ws-')" != "" ]
				then
					modules_list="$("${extract_build_style_values_script}" "APACHE:modules-list" "stripped")"
				fi
				if [ "${modules_list}" != "" ]
				then
					for module in ${modules_list}
					do
						if [ "$(${ECHO} ${module} | ${GREP} 'mpm_')" != "" ]
						then
							"${A2DISMOD}" mpm_prefork
						fi
						"${A2ENMOD}" ${module}
						"${A2ENCONF}" ${module}
					done
				fi
				"${TOUCH}" /etc/apache2/BUILT_FROM_REPO
			fi

			if [ "${MOD_SECURITY}" = "1" ]
			then
				if ( [ "${NO_REVERSE_PROXIES}" = "0" ] || ( [ "${NO_REVERSE_PROXIES}" != "0" ] && [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ] ) ) || [ "$("${HOSTNAME}" | "${GREP}" 'auth-')" != "" ]
				then
					${install_command} libapache2-mod-security2 ${tail_options}
					"${configure_mod_security_for_apache_script}"
				fi
			fi
		fi
	fi
	count="$((count + 1))"
done

if ( [ ! -x /usr/sbin/apache2 ] && [ ! -x /usr/local/apache2/bin/httpd ] ) && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR APACHE" "I believe that apache hasn't installed correctly, please investigate" "ERROR"
else
	"${TOUCH}" "${install_apache_script}"
fi
