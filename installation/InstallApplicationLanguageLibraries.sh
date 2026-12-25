#!/bin/sh
#: Name:        InstallApplicationLanguageLibraries.sh
#: Purpose:     Installs non-PHP application system libraries and records completion state
#: Author:      Peter Winter
#: Date:        25/12/2026
#: Version:     2.0
set -eu

HOME="$("${CAT:-cat}" /home/homedir.dat)"
[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]
then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
nala_wrapper_script="${HOME}/installation/nala_wrapper.sh"
marker_file="${HOME}/runtime/installedsoftware/InstallApplicationLanguageLibraries.sh"

if [ "$("${check_config_value_script}" APPLICATIONLANGUAGE:PHP)" = "0" ]
then
	exit 0
fi

application_libraries="$("${GREP:-grep}" "^REQUIRED_SOFTWARE_LIBRARIES:" "${HOME}/runtime/application.dat" 2>/dev/null | "${SED:-sed}" -e 's/^REQUIRED_SOFTWARE_LIBRARIES://g' -e 's/:/ /g' || true)"

if [ -n "${application_libraries}" ]
then
	"${nala_wrapper_script}" install -y ${application_libraries}
fi

"${MKDIR:-mkdir}" -p "$("${DIRNAME:-dirname}" "${marker_file}")"
"${TOUCH:-touch}" "${marker_file}"

