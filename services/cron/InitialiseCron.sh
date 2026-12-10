#!/bin/sh
#: Name:        InitialiseCron.sh
#: Purpose:     Generates and installs the root crontab schedule for authenticator, reverse proxy, and webserver nodes.
#: Author:      Peter Winter
#: Date:        16/12/2026
#: Version:     1.0
#:
#: Usage:       InitialiseCron.sh
#:              InitialiseCron.sh [-h|--help]
#:              Parameters:
#:              None       Detects node role from hostname (-auth-, -rp-, ws-) and deployment config via ExtractConfigValue.sh.
#:              Environment:
#:              HOME       Resolved automatically from /home/homedir.dat
#:              Dependencies:
#:              - /home/homedir.dat
#:              - ${HOME}/utilities/config/ExtractConfigValue.sh
#:              - ${HOME}/utilities/config/CheckConfigValue.sh
#:              - ${HOME}/utilities/config/ExtractBuildStyleValues.sh
#:              - ${HOME}/utilities/config/CheckBuildStyle.sh
#:              - ${HOME}/utilities/processing/RunServiceCommand.sh
#:              - External binaries: cat, echo, grep, cut, awk, hostname, mktemp, rm, crontab, shuf, nice, sleep
#:              Exit Codes:
#:              0          Root (and optional www-data) crontabs generated, installed, and cron service restarted cleanly
#:              1          Missing /home/homedir.dat, missing config helpers, or crontab installation failure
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
####################################################################################
set -e

# Resolve the toolkit root directory from /home/homedir.dat
if [ -r /home/homedir.dat ]
then
	HOME="$(cat /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"

	if [ "${1}" = "-h" ] || [ "${1}" = "--help" ]
	then
		"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
		exit 0
	fi

else
	"${ECHO}" "Error: Home configuration file missing at /home/homedir.dat" >&2
	exit 1
fi

extract_config_value_script="${HOME}/utilities/config/ExtractConfigValue.sh"
check_config_value_script="${HOME}/utilities/config/CheckConfigValue.sh"
extract_build_style_values_script="${HOME}/utilities/config/ExtractBuildStyleValues.sh"
check_build_style_script="${HOME}/utilities/config/CheckBuildStyle.sh"
check_webserver_is_up_script="${HOME}/webserver/CheckWebserverIsUp.sh"
warn_about_ssl_expiry_script="${HOME}/utilities/housekeeping/WarnAboutSSLExpiry.sh"
check_webroot_immutability_status_script="${HOME}/utilities/security/CheckWebrootImmutabilityStatus.sh"
remove_old_ip_from_reverse_proxy_ip_list_script="${HOME}/webserver/configuration/reverseproxy/RemoveOldIPFromReverseProxyIPList.sh"
ensure_reverse_proxy_webserver_i_ps_script="${HOME}/webserver/configuration/reverseproxy/EnsureReverseProxyWebserverIPs.sh"
obtain_basic_auth_credentials_script="${HOME}/services/security/basic-auth/ObtainBasicAuthCredentials.sh"
obtain_emails_script="${HOME}/webserver/configuration/reverseproxy/wire-guard/ObtainEmails.sh"
generate_server_peer_script="${HOME}/webserver/configuration/reverseproxy/wire-guard/GenerateServerPeer.sh"
generate_client_interface_and_peer_script="${HOME}/webserver/configuration/reverseproxy/wire-guard/GenerateClientInterfaceAndPeer.sh"
monitor_for_overload_script="${HOME}/utilities/status/MonitorForOverload.sh"
remove_expired_locks_script="${HOME}/utilities/housekeeping/RemoveExpiredLocks.sh"
execute_application_specific_cronjob_script="${HOME}/services/cron/ExecuteApplicationSpecificCronjob.sh"
setup_assets_store_script="${HOME}/services/datastore/assets/SetupAssetsStore.sh"
sync_filesystem_deltas_script="${HOME}/services/datastore/filesystem-deltas/SyncFilesystemDeltas.sh"
enforce_permissions_script="${HOME}/utilities/security/EnforcePermissions.sh"
backup_from_cron_script="${HOME}/services/cron/BackupFromCron.sh"
audit_ssh_connections_script="${HOME}/utilities/security/AuditSSHConnections.sh"
update_i_ps_script="${HOME}/utilities/processing/UpdateIPs.sh"
setup_firewall_from_cron_script="${HOME}/services/cron/SetupFirewallFromCron.sh"
marked_for_shutdown_script="${HOME}/utilities/status/MarkedForShutdown.sh"
check_network_manager_status_script="${HOME}/utilities/status/CheckNetworkManagerStatus.sh"
perform_emergency_restoration_from_cron_script="${HOME}/services/cron/PerformEmergencyRestorationFromCron.sh"
monitor_firewall_script="${HOME}/services/security/firewall/MonitorFirewall.sh"
monitor_cron_script="${HOME}/utilities/status/MonitorCron.sh"
renew_ssl_certificate_script="${HOME}/services/security/ssl/RenewSSLCertificate.sh"
remove_expired_logs_script="${HOME}/utilities/housekeeping/RemoveExpiredLogs.sh"
update_software_script="${HOME}/utilities/software/UpdateSoftware.sh"
update_and_upgrade_script="${HOME}/installation/UpdateAndUpgrade.sh"
load_monitoring_script="${HOME}/utilities/status/LoadMonitoring.sh"
archive_error_logs_script="${HOME}/utilities/housekeeping/ArchiveErrorLogs.sh"
restart_webserver_script="${HOME}/webserver/RestartWebserver.sh"
cleanup_at_reboot_script="${HOME}/utilities/housekeeping/CleanupAtReboot.sh"
get_ip_script="${HOME}/utilities/processing/GetIP.sh"
activate_config_datastore_lightweight_script="${HOME}/services/datastore/config/ActivateConfigDatastoreLightweight.sh"
activate_config_datastore_heavyweight_script="${HOME}/services/datastore/config/ActivateConfigDatastoreHeavyweight.sh"
virus_scan_script="${HOME}/utilities/security/VirusScan.sh"
run_service_command_script="${HOME}/utilities/processing/RunServiceCommand.sh"

if [ -z "${HOME}" ] || [ ! -d "${HOME}" ]
then
	"${ECHO}" "Error: Resolved HOME directory '${HOME}' is invalid." >&2
	exit 1
fi


# Verify required configuration helpers exist
config_extractor="${extract_config_value_script}"
config_checker="${check_config_value_script}"
style_extractor="${extract_build_style_values_script}"
style_checker="${check_build_style_script}"

if [ ! -x "${config_extractor}" ] || [ ! -x "${config_checker}" ] || [ ! -x "${style_extractor}" ] || [ ! -x "${style_checker}" ]
then
	"${ECHO}" "Error: One or more configuration helper scripts are missing or not executable under ${HOME}/utilities/config/" >&2
	exit 1
fi

# Build the new root crontab in a temporary staging file before installing via crontab(1)
tmp_cron="$(${MKTEMP})"
cleanup()
{
	"${RM}" -f "${tmp_cron}"
}
trap cleanup EXIT INT TERM HUP QUIT

# Resolve timezone and node hostname role once
node_hostname="$(${HOSTNAME})"
SERVER_TIMEZONE_CONTINENT="$("${config_extractor}" 'SERVERTIMEZONECONTINENT')"
SERVER_TIMEZONE_CITY="$("${config_extractor}" 'SERVERTIMEZONECITY')"

if [ ! -d ${HOME}/runtime/logs/crontab ]
then
	"${MKDIR}" -p ${HOME}/runtime/logs/crontab
fi

logging=" >>${HOME}/runtime/logs/crontab/log.out 2>>${HOME}/runtime/logs/crontab/err.out "

# Write global cron environment headers
{
	"${ECHO}" "MAILTO=''"
	"${ECHO}" "HOME=${HOME}"
	if [ -n "${SERVER_TIMEZONE_CONTINENT}" ] && [ -n "${SERVER_TIMEZONE_CITY}" ]
	then
		"${ECHO}" "TZ=:${SERVER_TIMEZONE_CONTINENT}/${SERVER_TIMEZONE_CITY}"
	fi
	} > "${tmp_cron}"

	# Helper to schedule sub-minute staggered jobs cleanly (step in seconds: 5 or 10)
	schedule_subminute_job()
	{
		step="${1}"
		cmd="${2}"
		offset=0
		while [ "${offset}" -lt 60 ]
		do
			if [ "${offset}" -eq 0 ]
			then
				"${ECHO}" "*/1 * * * * ${cmd}" >> "${tmp_cron}"
			else
				"${ECHO}" "*/1 * * * * ${SLEEP} ${offset} && ${cmd}" >> "${tmp_cron}"
			fi
			offset=$((offset + step))
		done
	}

	# Role-specific schedules
	case "${node_hostname}" in
		*-auth-*)
			WEBSERVER_CHOICE="$("${config_extractor}" 'WEBSERVERCHOICE')"
			AUTHENTICATOR_TYPE="$("${config_extractor}" 'AUTHENTICATORTYPE')"

			accept_ip_addresses_script="${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/AcceptIPAddresses.sh"
			generate_authentication_emails_script="${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/GenerateAuthenticationEmails.sh"
			generate_basic_auth_config_script="${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/GenerateBasicAuthConfig.sh"
			accept_email_addresses_script="${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/AcceptEmailAddresses.sh"	
			generate_authenticator_emails_script="${HOME}/webserver/configuration/authenticator/${AUTHENTICATOR_TYPE}/GenerateAuthenticatorEmails.sh"	
			allow_authenticator_ip_address_script="${HOME}/services/security/${AUTHENTICATOR_TYPE}/AllowAuthenticatorIPAddress.sh"

			"${ECHO}" "*/1 * * * * "${check_webserver_is_up_script}" ${WEBSERVER_CHOICE}" >> "${tmp_cron}"

			case "${AUTHENTICATOR_TYPE}" in
			firewall|whitelist)
				schedule_subminute_job 10 ""${accept_ip_addresses_script}" ${logging}"
				schedule_subminute_job 10 ""${generate_authentication_emails_script}" ${logging}"
				"${ECHO}" "*/1 * * * * ${FIND} /var/www/html/ip-address* -mmin +30 -type f -exec rm -fv {} \\;" >> "${tmp_cron}"
				;;
			basic-auth)
				schedule_subminute_job 10 ""${generate_basic_auth_config_script}" ${logging}"
				;;
			wire-guard)
				schedule_subminute_job 5 ""${accept_email_addresses_script}" ${logging}"
				"${ECHO}" "*/1 * * * * "${generate_authenticator_emails_script}" ${logging}" >> "${tmp_cron}"
				;;
		esac

		"${ECHO}" "45 4 * * * ${RM} -f ${HOME}/runtime/FIREWALL-ACTIVE" >> "${tmp_cron}"
		"${ECHO}" "@daily "${warn_about_ssl_expiry_script}" ${logging}" >> "${tmp_cron}"
		;;

		ws-*|*-rp-*)
			WEBSERVER_CHOICE="$("${config_extractor}" 'WEBSERVERCHOICE')"
			APPLICATION="$("${config_extractor}" 'APPLICATION')"

			# Webserver-only tasks
			case "${node_hostname}" in
			ws-*)
				if [ "${APPLICATION}" = "moodle" ] && [ -r "${HOME}/runtime/application.dat" ]
				then
					webroot_directory="$(${GREP} "^WEBROOT_DIRECTORY:" "${HOME}/runtime/application.dat" | ${AWK} -F':' '{print $NF}')"
					if [ -n "${webroot_directory}" ]
					then
						"${ECHO}" "*/1 * * * * ${SUDO} -u www-data ${PHP} ${webroot_directory}/admin/cli/cron.php ${logging}" >> "${tmp_cron}"
					fi
				fi
				"${ECHO}" "*/1 * * * * "${check_webroot_immutability_status_script}" ${logging}" >> "${tmp_cron}"
				"${ECHO}" "@daily "${warn_about_ssl_expiry_script}" ${logging}" >> "${tmp_cron}"
				;;
		esac

		# Reverse-proxy-only tasks
		case "${node_hostname}" in
			*-rp-*)
				"${ECHO}" "*/1 * * * * ${SLEEP} 40 && "${remove_old_ip_from_reverse_proxy_ip_list_script}" ${logging}" >> "${tmp_cron}"
				"${ECHO}" "*/1 * * * * ${SLEEP} 20 && "${remove_old_ip_from_reverse_proxy_ip_list_script}" ${logging}" >> "${tmp_cron}"
				"${ECHO}" "*/1 * * * * ${SLEEP} 30 && "${ensure_reverse_proxy_webserver_i_ps_script}" ${logging}" >> "${tmp_cron}"
				"${ECHO}" "*/1 * * * * "${ensure_reverse_proxy_webserver_i_ps_script}" ${logging}" >> "${tmp_cron}"

				if [ "$("${config_checker}" "NOAUTHENTICATORS:0")" != "1" ] && [ "$("${config_checker}" "NOREVERSEPROXIES:0")" != "1" ]
				then
					AUTHENTICATOR_TYPE="$("${config_extractor}" 'AUTHENTICATORTYPE')"
					case "${AUTHENTICATOR_TYPE}" in
					firewall|whitelist)
						schedule_subminute_job 10 ""${allow_authenticator_ip_address_script}" ${logging}"
						;;
					basic-auth)
						schedule_subminute_job 10 ""${obtain_basic_auth_credentials_script}" ${logging}"
						;;
					wire-guard)
						schedule_subminute_job 5 ""${obtain_emails_script}" ${logging}"
						schedule_subminute_job 5 ""${generate_server_peer_script}" ${logging}"
						schedule_subminute_job 5 ""${generate_client_interface_and_peer_script}" ${logging}"
						;;
				esac
			fi
			;;
		esac

		# Shared webserver & reverse proxy tasks (every minute)
		{
			"${ECHO}" "*/1 * * * * "${check_webserver_is_up_script}" ${WEBSERVER_CHOICE} ${logging}"
			"${ECHO}" "*/1 * * * * "${monitor_for_overload_script}" ${logging}"
			"${ECHO}" "*/1 * * * * "${remove_expired_locks_script}" ${logging}"
			"${ECHO}" "*/1 * * * * "${execute_application_specific_cronjob_script}" ${logging}"
			} >> "${tmp_cron}"

			if [ "$("${config_checker}" "PERSISTASSETSTODATASTORE:1")" = "1" ] || [ "$("${config_checker}" "PERSISTASSETSTODATASTORE:2")" = "1" ]
			then
				"${ECHO}" "*/1 * * * * "${setup_assets_store_script}" ${logging}" >> "${tmp_cron}"
			fi

			if [ "$("${config_checker}" "SYNCWEBROOTS:1")" = "1" ]
			then
				"${ECHO}" "@reboot ${sync_filesystem_deltas_script} db sync '/var/www/html' 'webroot-sync' ${logging}" >> "${tmp_cron}"
				"${ECHO}" "*/1 * * * * end=\$(( \$(${DATE} +\\%s) + 55 )); while [ \"\$(${DATE} +\\%s)\" -lt \"\${end}\" ]; do ${sync_filesystem_deltas_script} db sync '/var/www/html' 'webroot-sync' ${logging}; ${SLEEP} 5; done" >> "${tmp_cron}"
				"${ECHO}" "0 3 * * * ${sync_filesystem_deltas_script} db housekeep '/var/www/html' 'webroot-sync' >/dev/null 2>&1" >> "${tmp_cron}"
			fi

			# Scheduled webroot backup jobs
			{
				"${ECHO}" "30 1 * * * "${enforce_permissions_script}" ${logging}"
				"${ECHO}" "2 * * * * "${backup_from_cron_script}" 'hourly' '' '15' ${logging}"
				"${ECHO}" "30 2 * * * "${backup_from_cron_script}" 'daily' '' '15' ${logging}"
				"${ECHO}" "30 3 * * 7 "${backup_from_cron_script}" 'weekly' '' '15' ${logging}"
				"${ECHO}" "30 4 1 * * "${backup_from_cron_script}" 'monthly' '' '15' ${logging}"
				"${ECHO}" "30 5 1 Jan,Mar,May,Jul,Sep,Nov * "${backup_from_cron_script}" 'bimonthly' '' '15' ${logging}"
				} >> "${tmp_cron}"
				;;
			esac

			# Common system maintenance, security, and monitoring jobs across all node roles
			{
				"${ECHO}" "*/1 * * * * "${audit_ssh_connections_script}" ${logging}"
				"${ECHO}" "*/1 * * * * "${update_i_ps_script}" ${logging}"
				"${ECHO}" "*/1 * * * * ${SLEEP} 30 && "${update_i_ps_script}" ${logging}"
				"${ECHO}" "*/1 * * * * "${setup_firewall_from_cron_script}" ${logging}"
				"${ECHO}" "*/1 * * * * "${marked_for_shutdown_script}" ${logging}"
				"${ECHO}" "*/1 * * * * "${check_network_manager_status_script}" ${logging}"
				"${ECHO}" "*/1 * * * * "${perform_emergency_restoration_from_cron_script}" ${logging}"
				"${ECHO}" "*/5 * * * * ${SLEEP} 23 && "${monitor_firewall_script}" ${logging}"
				"${ECHO}" "*/10 * * * * "${monitor_cron_script}" ${logging}"
				"${ECHO}" "35 3 * * * "${renew_ssl_certificate_script}" ${logging}"
				"${ECHO}" "30 3 * * * "${remove_expired_logs_script}" ${logging}"
				"${ECHO}" "22 4 * * * "${update_software_script}" ${logging}"
				"${ECHO}" "44 4 * * * "${update_and_upgrade_script}" ${logging}"
				"${ECHO}" "@hourly "${load_monitoring_script}" ${logging}"
				"${ECHO}" "@daily "${archive_error_logs_script}" ${logging}"
				} >> "${tmp_cron}"

				# Reboot initialization tasks
				{
					"${ECHO}" "@reboot "${check_network_manager_status_script}" ${logging}"
					"${ECHO}" "@reboot "${restart_webserver_script}" ${logging}"
					"${ECHO}" "@reboot "${cleanup_at_reboot_script}" ${logging}"
					"${ECHO}" "@reboot "${get_ip_script}" ${logging}"
					"${ECHO}" "@reboot "${remove_expired_locks_script}" reboot ${logging}"
					"${ECHO}" "@reboot "${load_monitoring_script}" 'reboot' ${logging}"
					} >> "${tmp_cron}"

					datastore_style="$("${style_extractor}" "DATASTORECONFIGSTYLE" | ${AWK} -F':' '{print $NF}')"
					case "${datastore_style}" in
						lightweight)
							"${ECHO}" "@reboot "${activate_config_datastore_lightweight_script}" ${logging}" >> "${tmp_cron}"
							;;
						heavyweight)
							"${ECHO}" "@reboot "${activate_config_datastore_heavyweight_script}" ${logging}" >> "${tmp_cron}"
							;;
					esac

					# Optional scheduled virus scan based on build style
					if [ "$("${style_checker}" 'VIRUSSCANNER:')" = "1" ]
					then
						periodicity="$("${style_extractor}" 'VIRUSSCANNER' | "${AWK}" -F':' '{print $NF}')"
						case "${periodicity}" in
							daily|weekly|monthly)
								"${ECHO}" "@${periodicity} ${SLEEP} \\$(${SHUF} -i1-1000 -n1) && ${NICE} -n 15 "${virus_scan_script}" ${logging}" >> "${tmp_cron}"
								;;
						esac
					fi

					# Install the staged root crontab safely via crontab(1)
					if ! "${CRONTAB}" -u root "${tmp_cron}"
					then
						"${ECHO}" "Error: Failed to install root crontab from staging file." >&2
						exit 1
					fi

					# Reload existing www-data crontab if present
					if [ -f /var/spool/cron/crontabs/www-data ]
					then
						"${CRONTAB}" -u www-data /var/spool/cron/crontabs/www-data
					fi

					# Restart the cron daemon to apply schedule changes cleanly
					service_runner="${run_service_command_script}"
					if [ -x "${service_runner}" ]
					then
						"${service_runner}" "cron" restart
					else
						"${ECHO}" "Error: Service runner missing or not executable at ${service_runner}" >&2
						exit 1
					fi

					exit 0
