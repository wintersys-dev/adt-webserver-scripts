#!/bin/sh
#: Name:        BuildApacheFromSource.sh
#: Purpose:     This will install and compile apache from source code. This has the advantage that its
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       BuildApacheFromSource.sh [options]
#:              BuildApacheFromSource.sh [-h|--help]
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
clone_repository_script="${HOME}/services/git/CloneRepository.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"
install_apache_script="${HOME}/runtime/installedsoftware/InstallApache.sh"

export HOME=$("${CAT}" /home/homedir.dat)

BUILDOS="$("${extract_config_value_script}" 'BUILDOS')"

if [ ! -d /usr/local/apache2 ]
then
	"${MKDIR}" /usr/local/apache2
fi

if [ -d /etc/apache2 ]
then
	"${MKDIR}" /etc/apache2
fi

cwd="$(${PWD})"

cd /usr/local/src/

apache_git_branch="$("${extract_build_style_values_script}" "APACHE:git-branch" "stripped")"
apr_git_branch="$("${extract_build_style_values_script}" "APACHE:apr:git-branch" "stripped")"
apr_util_git_branch="$("${extract_build_style_values_script}" "APACHE:apr-util:git-branch" "stripped")"

apache_sourcecode_url="$("${extract_build_style_values_script}" "APACHE:sourcecode_url" "stripped")"
apache_sha256_url="$("${extract_build_style_values_script}" "APACHE:sha256_url" "stripped")"
apache_sha512_url="$("${extract_build_style_values_script}" "APACHE:sha512_url" "stripped")"

apr_sourcecode_url="$("${extract_build_style_values_script}" "APACHE:apr_sourcecode_url" "stripped")"
apr_sha256_url="$("${extract_build_style_values_script}" "APACHE:apr_sha256_url" "stripped")"

apr_util_sourcecode_url="$("${extract_build_style_values_script}" "APACHE:apr_util_sourcecode_url" "stripped")"
apr_util_sha256_url="$("${extract_build_style_values_script}" "APACHE:apr_util_sha256_url" "stripped")"

if [ "${apache_git_branch}" != "" ] && [ "${apr_git_branch}" != "" ] && [ "${apr_util_git_branch}" != "" ]
then
	"${GIT}" config --global advice.detachedHead false

	"${clone_repository_script}" "apache" "${apache_git_branch}" "/usr/local/src" "github" "httpd"
	cd httpd
	"${clone_repository_script}" "apache" "${apr_git_branch}" "/usr/local/src/srclib/apr" "github" "apr"
	"${clone_repository_script}" "apache" "${apr_util_git_branch}" "/usr/local/src/srclib/apr-util" "github" "apr-util"
	./buildconf
elif [ "${apache_sourcecode_url}" != "" ] && ( [ "${apache_sha256_url}" != "" ] || [ "${apache_sha512_url}" != "" ] )
then
	"${WGET}" ${apache_sourcecode_url}
	"${WGET}" ${apache_sha256_url}
	"${WGET}" ${apache_sha512_url}

	apache_sourcecode_file="$(${ECHO} ${apache_sourcecode_url} | ${AWK} -F'/' '{print $NF}')"
	apache_sha256_file="$(${ECHO} ${apache_sha256_url} | ${AWK} -F'/' '{print $NF}')"
	apache_sha512_file="$(${ECHO} ${apache_sha512_url} | ${AWK} -F'/' '{print $NF}')"
	verified="no"
	if [ "$(${SHA256SUM} --check /usr/local/src/${apache_sha256_file} | ${GREP} "OK")" != "" ]
	then
		verified="yes"
	fi

	if [ "$(${SHA512SUM} --check /usr/local/src/${apache_sha512_file} | ${GREP} "OK")" != "" ]
	then
		verified="yes"
	fi

	if [ "${verified}" = "no" ]
	then
		exit
	fi

	"${TAR}" -xvzf /usr/local/src/${apache_sourcecode_file} -C /usr/local/src
	"${RM}" /usr/local/src/*tar*
	"${MV}"  /usr/local/src/httpd-* /usr/local/src/httpd

	cd /usr/local/src

	"${WGET}" ${apr_sourcecode_url}
	"${WGET}" ${apr_sha256_url}

	apr_sourcecode_file="$(${ECHO} ${apr_sourcecode_url} | ${AWK} -F'/' '{print $NF}')"
	apr_sha256_file="$(${ECHO} ${apr_sha256_url} | ${AWK} -F'/' '{print $NF}')"

	verified="no"
	if [ "$(${SHA256SUM} --check /usr/local/src/${apr_sha256_file} | ${GREP} "OK")" != "" ]
	then
		verified="yes"
	fi

	if [ "${verified}" = "no" ]
	then
		exit
	fi

	"${TAR}" -xvzf /usr/local/src/${apr_sourcecode_file} -C /usr/local/src/httpd/srclib
	"${RM}" /usr/local/src/*tar*

	"${MV}" /usr/local/src/httpd/srclib/apr* /usr/local/src/httpd/srclib/apr

	cd /usr/local/src

	"${WGET}" ${apr_util_sourcecode_url}
	"${WGET}" ${apr_util_sha256_url}

	apr_util_sourcecode_file="$(${ECHO} ${apr_util_sourcecode_url} | ${AWK} -F'/' '{print $NF}')"
	apr_util_sha256_file="$(${ECHO} ${apr_util_sha256_url} | ${AWK} -F'/' '{print $NF}')"

	verified="no"
	if [ "$(${SHA256SUM} --check /usr/local/src/${apr_util_sha256_file} | ${GREP} "OK")" != "" ]
	then
		verified="yes"
	fi

	if [ "${verified}" = "no" ]
	then
		exit
	fi

	"${TAR}" -xvzf /usr/local/src/${apr_util_sourcecode_file} -C /usr/local/src/httpd/srclib
	"${RM}" /usr/local/src/*tar*

	"${MV}" /usr/local/src/httpd/srclib/apr-util* /usr/local/src/httpd/srclib/apr-util
fi

cd /usr/local/src/httpd

#Get the list of custom modules we are building, if any at all

if [ "$(${HOSTNAME} | ${GREP} '\-rp-')" != "" ]
then
	apache_modules="proxy proxy_http headers ssl proxy_balancer lbmethod_byrequests slotmem_shm unixd log_config logio rewrite mime socache_shmcb dir authn_core auth_basic authn_file authz_user authz_core authz_host"
else
	apache_modules="$("${extract_build_style_values_script}" "APACHE:modules-list" "stripped" | ${SED} 's/source//g')"
fi

apache_static_modules="$("${extract_build_style_values_script}" "APACHE:static-modules-list" "stripped" | ${SED} 's/source//g')"

if [ "$(${ECHO} ${apache_static_modules} | ${GREP} mpm_prefork)" ]
then
	mpm_style="prefork"
elif [ "$(${ECHO} ${apache_static_modules} | ${GREP} mpm_worker)" ]
then
	mpm_style="worker"
elif [ "$(${ECHO} ${apache_static_modules} | ${GREP} mpm_event)" ]
then
	mpm_style="event"
fi

#If we are configured with a custom list of modules, build with the modules otherwise perform our default build
if [ "${apache_modules}" != "" ]
then

	options=' --enable-layout=Debian --with-program-name=apache2 --host=x86_64-pc-linux-gnu --target=x86_64-pc-linux-gnu --build=x86_64-pc-linux-gnu --prefix=/ --sysconfdir=/etc/apache2 --enable-mods-shared="'${apache_modules}'"  --enable-nonportable-atomics=yes --with-mpm='${mpm_style}' --with-nghttp2 --enable-ssl --enable-so --enable-http2  --enable-deflate --without-pdo-sqlite --without-sqlite3'
else
	options=" --enable-layout=Debian --with-program-name=apache2 --host=x86_64-pc-linux-gnu --target=x86_64-pc-linux-gnu --build=x86_64-pc-linux-gnu --prefix=/ --sysconfdir=/etc/apache2 --enable-mods-shared=all --enable-nonportable-atomics=yes --with-mpm='${mpm_style}' --with-nghttp2 --enable-ssl --enable-so --enable-http2  --enable-deflate --without-pdo-sqlite --without-sqlite3"
fi

if [ "${apache_static_modules}" != "" ]
then
	options="${options}"' --enable-mods-static="'${apache_static_modules}'"'
fi

./configure ${options}

"${MAKE}"
"${MAKE}" install

if [ ! -f /etc/apache2/modules.conf ]
then
	"${TOUCH}" /etc/apache2/modules.conf
else
	"${CP}" /dev/null /etc/apache2/modules.conf
fi

for apache_module in ${apache_modules}
do
	"${ECHO}" "LoadModule ${apache_module}_module /usr/lib/apache2/modules/mod_${apache_module}.so" >> /etc/apache2/modules.conf
done

#Make apache avaiable as a service and enable and start it
if [ -f ${HOME}/installation/apache/apache.service ]
then
	"${CP}" ${HOME}/installation/apache/apache.service /lib/systemd/system/apache2.service
	"${CHMOD}" 644 /lib/systemd/system/apache2.service
fi

"${run_service_command_script}" apache2 enable
"${run_service_command_script}" apache2 start

cd ${cwd}

"${TOUCH}" /etc/apache2/BUILT_FROM_SOURCE
"${TOUCH}" "${install_apache_script}"
