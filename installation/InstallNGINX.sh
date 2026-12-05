#!/bin/sh
#: Name:        InstallNGINX.sh
#: Purpose:     This script will install the nginx webserver
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InstallNGINX.sh [options]
#:              InstallNGINX.sh [-h|--help]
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
configure_mod_security_for_nginx_script="${HOME}/installation/modsecurity/ConfigureModSecurityForNginx.sh"
build_nginx_from_source_script="${HOME}/installation/nginx/BuildNginxFromSource.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
send_email_script="${HOME}/services/email/SendEmail.sh"
install_nginx_script="${HOME}/runtime/installedsoftware/InstallNGINX.sh"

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

MOD_SECURITY="$("${extract_config_value_script}" 'MODSECURITY')"
NO_REVERSE_PROXIES="$("${extract_config_value_script}" 'NOREVERSEPROXIES')"

manager=""
options=""
tail_options=""
if [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "apt" ]
then
	manager="${APT}"
	options="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y"
	options1="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -o Dpkg::Options::=--force-confold -qq -y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "apt-get" ]
then
	manager="${APT_GET}"
	options="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -qq -y"
	options1="-o DPkg::Lock::Timeout=-1 -o Dpkg::Use-Pty=0 -o Dpkg::Options::=--force-confold -qq -y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "nala" ]
then
	manager="${nala_wrapper_script}"
	tail_options="-y"
elif [ "$("${extract_build_style_values_script}" "PACKAGEMANAGER" | ${AWK} -F':' '{print $NF}')" = "aptitude" ]
then
	manager="${aptitude_wrapper_script}"
	options="-y -o Dpkg::Options::='--force-confdef' -o Dpkg::Options::='--force-confold'"
fi

"${purge_apache_script}"

cloud_init="0"
if [ "$("${extract_build_style_values_script}" "NGINX" | ${GREP} ':cloud-init')" != "" ]
then
	cloud_init="1"
fi

export DEBIAN_FRONTEND=noninteractive
update_command="${manager} ${options} update "
install_command="${manager} ${options} install "
install_command_confold="${manager} ${options1} install "

count="0"
while ( [ ! -f /usr/sbin/nginx ] || [ "${cloud_init}" = "1" ] ) && [ "${count}" -lt "5" ]
do
	if [ "${manager}" != "" ]
	then
		if [ "${BUILDOS}" = "ubuntu" ]
		then
			if [ "$(${HOSTNAME} | ${GREP} '\-auth-')" != "" ]
			then
				eval ${install_command} apache2-utils ${tail_options}
			fi

			if [ "$("${check_build_style_script}" 'NGINX:source')" = "1" ]
			then
				if [ ! -f /etc/nginx/BUILT_FROM_SOURCE ]
				then
					software_package_list="$("${extract_build_style_values_script}" "NGINX:software-packages" "stripped")"
					if [ "${software_package_list}" != "" ]
					then
						eval ${install_command} ${software_package_list} ${tail_options}
					fi
					if [ "${MOD_SECURITY}" = "1" ]
					then
						if ( [ "${NO_REVERSE_PROXIES}" = "0" ] || ( [ "${NO_REVERSE_PROXIES}" != "0" ] && [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ] ) ) || [ "$("${HOSTNAME}" | "${GREP}" 'auth-')" != "" ]
						then
							${install_command} g++ apt-utils autoconf automake build-essential libcurl4-openssl-dev libgeoip-dev liblmdb-dev libpcre2-dev libtool libxml2-dev libyajl-dev pkgconf zlib1g-dev ${tail_options}
							"${configure_mod_security_for_nginx_script}"
						fi
					fi
					"${build_nginx_from_source_script}" "Ubuntu"
				fi

				#Make sure nginx avaiable as a service and enable and start it
				if [ ! -f /lib/systemd/services/nginx.service ]
				then
					"${CP}" ${HOME}/installation/nginx/nginx.service /lib/systemd/services/nginx.service
					"${run_service_command_script}" nginx restart
				fi
			elif [ "$("${check_build_style_script}" 'NGINX:repo:os')" = "1" ]
			then
				eval ${install_command} nginx ${tail_options}
			elif [ "$("${check_build_style_script}" 'NGINX:repo:official')" = "1" ]
			then
				eval ${install_command} curl gnupg2 ca-certificates lsb-release ubuntu-keyring ${tail_options}

				if [ ! -d ${HOME}/.gnupg ]
				then
					"${MKDIR}" -p ${HOME}/.gnupg
				fi
				"${CHMOD}" 700 ${HOME}/.gnupg

				"${CURL}" https://nginx.org/keys/nginx_signing.key | "${GPG}" --dearmor | "${TEE}" /usr/share/keyrings/nginx-archive-keyring.gpg >/dev/null

				if [ "$(${GPG} --dry-run --quiet --no-keyring --import --import-options import-show /usr/share/keyrings/nginx-archive-keyring.gpg | ${EGREP} "8540A6F18833A80E9C1653A42FD21310B49F6B46|573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62|9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3" | ${WC} -l)" = "3" ]
				then
					echo "here3"
					if [ "$("${check_build_style_script}" 'NGINX:mainline')" = "1" ]
					then
						"${ECHO}" "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/mainline/ubuntu $(lsb_release -cs) nginx" | "${TEE}" /etc/apt/sources.list.d/nginx.list
					else
						"${ECHO}" "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/ubuntu $(lsb_release -cs) nginx" | "${TEE}" /etc/apt/sources.list.d/nginx.list
					fi
					"${ECHO}" -e "Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n" | "${TEE}" /etc/apt/preferences.d/99nginx
					eval ${update_command}
					eval ${install_command_confold} nginx ${tail_options}
				fi
				"${run_service_command_script}" "unmask" "nginx"
			fi
			if [ "$("${check_build_style_script}" 'NGINX:repo:official')" = "1" ] ||  [ "$("${check_build_style_script}" 'NGINX:repo:os')" = "1" ] || [ "$("${extract_build_style_values_script}" "NGINX" | "${AWK}" -F':' '{print $NF}')" = "cloud-init" ]
			then

				if [ "$(${HOSTNAME} | ${GREP} 'auth-')" != "" ]
				then
					modules_list=""
				elif [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ]
				then
					modules_list=""
				elif [ "$(${HOSTNAME} | ${GREP} '^ws-')" != "" ]
				then
					modules_list="$("${extract_build_style_values_script}" "NGINX:modules-list" "stripped")"
				fi

				if [ "${modules_list}" != "" ]
				then
					eval ${install_command} ${modules_list} ${tail_options}
				fi
				"${TOUCH}" /etc/nginx/BUILT_FROM_REPO
			fi

		fi

		if [ "${BUILDOS}" = "debian" ]
		then
			if [ "$(${HOSTNAME} | ${GREP} '\-auth-')" != "" ]
			then
				eval ${install_command} apache2-utils ${tail_options}
			fi

			if [ "$("${check_build_style_script}" 'NGINX:source')" = "1" ]
			then
				if [ ! -f /etc/nginx/BUILT_FROM_SOURCE ]
				then
					software_package_list="$("${extract_build_style_values_script}" "NGINX:software-packages" "stripped")"
					if [ "${software_package_list}" != "" ]
					then
						eval ${install_command} ${software_package_list} ${tail_options}
					fi

					if [ "${MOD_SECURITY}" = "1" ]
					then
						if ( [ "${NO_REVERSE_PROXIES}" = "0" ] || ( [ "${NO_REVERSE_PROXIES}" != "0" ] && [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ] ) ) || [ "$("${HOSTNAME}" | "${GREP}" 'auth-')" != "" ]
						then
							${install_command} g++ apt-utils autoconf automake build-essential libcurl4-openssl-dev libgeoip-dev liblmdb-dev libpcre2-dev libtool libxml2-dev libyajl-dev pkgconf zlib1g-dev ${tail_options}
							"${configure_mod_security_for_nginx_script}"
						fi
					fi
					"${build_nginx_from_source_script}" "Debian"
				fi
				#Make sure nginx avaiable as a service and enable and start it
				if [ ! -f /lib/systemd/services/nginx.service ]
				then
					"${CP}" ${HOME}/installation/nginx/nginx.service /lib/systemd/services/nginx.service
					"${run_service_command_script}" nginx restart
				fi
			elif [ "$("${check_build_style_script}" 'NGINX:repo:os')" = "1" ]
			then
				eval ${install_command} nginx ${tail_options}
			elif [ "$("${check_build_style_script}" 'NGINX:repo:official')" = "1" ]
			then
				eval ${install_command} curl gnupg2 ca-certificates lsb-release debian-archive-keyring ${tail_options}
				"${MKDIR}" /root/.gnupg && "${CHMOD}" 700 /root/.gnupg
				"${MKDIR}" ${HOME}/.gnupg && "${CHMOD}" 700 ${HOME}/.gnupg

				if [ ! -d ${HOME}/.gnupg ]
				then
					"${MKDIR}" -p ${HOME}/.gnupg
				fi
				"${CHMOD}" 700 ${HOME}/.gnup

				"${CURL}" https://nginx.org/keys/nginx_signing.key | "${GPG}" --dearmor | "${TEE}" /usr/share/keyrings/nginx-archive-keyring.gpg >/dev/null
				if [ "$(${GPG} --dry-run --quiet --no-keyring --import --import-options import-show /usr/share/keyrings/nginx-archive-keyring.gpg | ${EGREP} "8540A6F18833A80E9C1653A42FD21310B49F6B46|573BFD6B3D8FBC641079A6ABABF5BD827BD9BF62|9E9BE90EACBCDE69FE9B204CBCDCD8A38D88A2B3" | ${WC} -l)" = "3" ]
				then
					if [ "$("${check_build_style_script}" 'NGINX:mainline')" = "1" ]
					then
						"${ECHO}" "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/mainline/debian $(lsb_release -cs) nginx" | "${TEE}" /etc/apt/sources.list.d/nginx.list
					else
						"${ECHO}" "deb [signed-by=/usr/share/keyrings/nginx-archive-keyring.gpg] https://nginx.org/packages/debian $(lsb_release -cs) nginx" | "${TEE}" /etc/apt/sources.list.d/nginx.list
					fi
					"${ECHO}" -e "Package: *\nPin: origin nginx.org\nPin: release o=nginx\nPin-Priority: 900\n" | "${TEE}" /etc/apt/preferences.d/99nginx
					eval ${update_command}
					eval ${install_command_confold} nginx ${tail_options}
				fi
				if [ "$("${check_build_style_script}" 'NGINX:repo:official')" = "1" ] ||  [ "$("${check_build_style_script}" 'NGINX:repo:os')" = "1" ] || [ "$("${extract_build_style_values_script}" "NGINX" | "${AWK}" -F':' '{print $NF}')" = "cloud-init" ]
				then

					if [ "$(${HOSTNAME} | ${GREP} 'auth-')" != "" ]
					then
						modules_list=""
					elif [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ]
					then
						modules_list=""
					elif [ "$(${HOSTNAME} | ${GREP} '^ws-')" != "" ]
					then
						modules_list="$("${extract_build_style_values_script}" "NGINX:modules-list" "stripped")"
					fi

					if [ "${modules_list}" != "" ]
					then
						eval ${install_command} ${modules_list} ${tail_options}
					fi
					"${run_service_command_script}" "unmask" "nginx"
					"${TOUCH}" /etc/nginx/BUILT_FROM_REPO
				fi
			fi
		fi
	fi
	count="$((count + 1))"
done

if [ ! -x /usr/sbin/nginx ] && [ "${count}" = "5" ]
then
	"${send_email_script}" "INSTALLATION ERROR NGINX" "I believe that nginx hasn't installed correctly, please investigate" "ERROR"
else
	"${TOUCH}" "${install_nginx_script}"
fi
