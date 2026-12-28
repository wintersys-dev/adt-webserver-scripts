#!/bin/sh
#: Name:        GenerateSnapshot.sh
#: Purpose:     Pluggable golden snapshot orchestrator across Linode, Exoscale, DigitalOcean & Vultr.
#:              Generates a software manifest, generalises the target VM, shrinks/exports its disk,
#:              and writes .qcow2 + .sha256 + .manifest on the build machine.
#: Author:      Peter Winter
#: Date:        28/12/2026
#: Version:     2.1
#:
#: Usage:       GenerateSnapshot.sh --provider PROVIDER --name MACHINE_NAME [--region REGION] [--out PATH] [--skip-generalise]
set -eu
umask 022

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
elif [ -r /home/buildhome.dat ]; then
	HOME="$("${CAT:-cat}" /home/buildhome.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
	"${GREP:-grep}" '^#:' "$0" | "${CUT:-cut}" -c 4-
	exit 0
fi

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
DRIVER_DIR="${DRIVER_DIR:-${SCRIPT_DIR}/drivers}"

PROVIDER=""
MACHINE_NAME=""
REGION="ch-gva-2"
OUT_QCOW2=""
SKIP_GENERALISE=0
WORK_DIR="/var/tmp/generate-snapshot-$$"

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
cleanup() { [ -n "${WORK_DIR:-}" ] && [ -d "${WORK_DIR}" ] && "${RM:-rm}" -rf "${WORK_DIR}"; }

prompt_secret() {
	VAR_NAME="$1"
	PROMPT_TEXT="$2"
	eval "CUR_VAL=\${${VAR_NAME}:-}"
	[ -n "${CUR_VAL}" ] && return 0
	[ -t 0 ] || [ -r /dev/tty ] || die "Required credential ${VAR_NAME} is not set"

	"${PRINTF:-printf}" "%s: " "${PROMPT_TEXT}" >/dev/tty
	stty -echo </dev/tty 2>/dev/null || true
	read -r INPUT_VAL </dev/tty
	stty echo </dev/tty 2>/dev/null || true
	"${PRINTF:-printf}" "\n" >/dev/tty

	[ -n "${INPUT_VAL}" ] || die "Empty value provided for ${VAR_NAME}"
	export "${VAR_NAME}=${INPUT_VAL}"
}

validate_arguments() {
	while [ "$#" -gt 0 ]; do
		case "$1" in
			--provider)        [ "$#" -ge 2 ] || die "Missing provider"; PROVIDER="$2"; shift 2 ;;
			--name)            [ "$#" -ge 2 ] || die "Missing name"; MACHINE_NAME="$2"; shift 2 ;;
			--region)          [ "$#" -ge 2 ] || die "Missing region"; REGION="$2"; shift 2 ;;
			--out)             [ "$#" -ge 2 ] || die "Missing out"; OUT_QCOW2="$2"; shift 2 ;;
			--skip-generalise) SKIP_GENERALISE=1; shift 1 ;;
			*)                 die "Unknown argument: $1" ;;
		esac
	done

	[ -n "${PROVIDER}" ] && [ -n "${MACHINE_NAME}" ] || die "--provider and --name are required"
	case "${PROVIDER}" in *[!a-zA-Z0-9_-]*|"") die "Invalid provider: ${PROVIDER}" ;; esac
	[ -n "${OUT_QCOW2}" ] || OUT_QCOW2="/var/tmp/wintersys-snapshots/${MACHINE_NAME}.qcow2"
}

check_environment() {
	for CMD in curl jq openssl ssh ssh-keyscan qemu-img sha256sum; do
		command -v "${CMD}" >/dev/null 2>&1 || die "Missing core dependency: ${CMD}"
	done

	DRIVER_FILE="${DRIVER_DIR}/${PROVIDER}.sh"
	[ -r "${DRIVER_FILE}" ] || die "Provider driver not found: ${DRIVER_FILE}"
	. "${DRIVER_FILE}"

	driver_check_dependencies
}

generate_remote_manifest() {
	MANIFEST_FILE="${OUT_QCOW2%.qcow2}.manifest"
	SNAP_BASE="$(basename "${OUT_QCOW2%.qcow2}")"
	log "Capturing software manifest from '${MACHINE_NAME}' (${INST_IP}) -> ${MANIFEST_FILE}"

	ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes \
		"root@${INST_IP}" "SNAPSHOT_NAME='${SNAP_BASE}' sh -s" > "${MANIFEST_FILE}" <<'EOF' || die "Failed to capture software manifest from ${INST_IP}"
set -eu
OS_PRETTY="unknown"
[ -r /etc/os-release ] && OS_PRETTY="$(awk -F= '/^PRETTY_NAME=/ {gsub(/"/, "", $2); print $2; exit}' /etc/os-release)"

WEBSERVER="none"; WEBSERVER_VER="none"
if command -v nginx >/dev/null 2>&1; then
	WEBSERVER="nginx"; WEBSERVER_VER="$(nginx -v 2>&1 | awk -F/ '{print $2}' | head -n 1)"
elif command -v apache2 >/dev/null 2>&1; then
	WEBSERVER="apache2"; WEBSERVER_VER="$(apache2 -v 2>/dev/null | awk -F'[ /]' '/Server version/ {print $4; exit}')"
elif command -v lighttpd >/dev/null 2>&1; then
	WEBSERVER="lighttpd"; WEBSERVER_VER="$(lighttpd -v 2>/dev/null | awk -F'[ /]' '{print $2; exit}')"
fi

PHP_VER="none"; PHP_MODULES="none"
if command -v php >/dev/null 2>&1; then
	PHP_VER="$(php -r 'echo PHP_VERSION;' 2>/dev/null || php -v | awk 'NR==1 {print $2}')"
	PHP_MODULES="$(php -m 2>/dev/null | grep -Ev '^(\[|$)' | tr '\n' ',' | sed 's/,$//')"
fi

DATABASE="none"; DATABASE_VER="none"
if command -v mariadb >/dev/null 2>&1; then
	DATABASE="mariadb"; DATABASE_VER="$(mariadb --version 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+/) {gsub(/,.*/, "", $i); print $i; exit}}')"
elif command -v mysqld >/dev/null 2>&1; then
	DATABASE="mysql"; DATABASE_VER="$(mysqld --version 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+/) {gsub(/,.*/, "", $i); print $i; exit}}')"
elif command -v postgres >/dev/null 2>&1; then
	DATABASE="postgresql"; DATABASE_VER="$(postgres --version 2>/dev/null | awk '{print $3; exit}')"
fi

CLOUD_INIT_VER="$(cloud-init --version 2>&1 | awk '{print $NF}' | head -n 1 || printf 'none')"
WIREGUARD_VER="$(wg --version 2>&1 | awk '{print $2}' | head -n 1 || printf 'none')"
ENABLED_SERVICES="$(systemctl list-unit-files --type=service --state=enabled --no-legend 2>/dev/null \

	| awk '$1 ~ /^(nginx|apache2|lighttpd|php.*-fpm|mariadb|mysql|postgresql|wg-quick@|haproxy|cloud-init)/ {print $1}' \
	| tr '\n' ',' | sed 's/,$//')"

printf "# Wintersys ADT Golden Snapshot Software Manifest\n"
printf "SNAPSHOT_NAME=%s\n" "${SNAPSHOT_NAME}"
printf "CAPTURED_UTC=%s\n" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
printf "OS=%s\n" "${OS_PRETTY}"
printf "KERNEL=%s\n" "$(uname -r)"
printf "ARCH=%s\n" "$(uname -m)"
printf "WEBSERVER=%s\n" "${WEBSERVER}"
printf "WEBSERVER_VERSION=%s\n" "${WEBSERVER_VER}"
printf "PHP_VERSION=%s\n" "${PHP_VER}"
printf "PHP_MODULES=%s\n" "${PHP_MODULES:-none}"
printf "DATABASE=%s\n" "${DATABASE}"
printf "DATABASE_VERSION=%s\n" "${DATABASE_VER}"
printf "CLOUD_INIT_VERSION=%s\n" "${CLOUD_INIT_VER:-none}"
printf "WIREGUARD_VERSION=%s\n" "${WIREGUARD_VER:-none}"
printf "ENABLED_SERVICES=%s\n" "${ENABLED_SERVICES:-none}"
EOF
}

generalise_remote_vm() {
	[ "${SKIP_GENERALISE}" -eq 1 ] && return 0
	log "Generalising '${MACHINE_NAME}' (${INST_IP}) via GeneraliseADTServer.sh"
	ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o BatchMode=yes "root@${INST_IP}" \
		'cd / && HOME="$(cat /home/homedir.dat)" && "${HOME}/utilities/processing/GeneraliseADTServer.sh" --yes --poweroff' \
		|| die "Remote generalisation failed on ${INST_IP}"
	sleep 10
}

trap cleanup EXIT
trap 'exit 1' HUP INT TERM

validate_arguments "$@"
check_environment
"${MKDIR:-mkdir}" -p "$(dirname "${OUT_QCOW2}")"

INST_ID=""
INST_IP=""
log "Resolving instance '${MACHINE_NAME}' via ${PROVIDER} driver"
driver_resolve_instance "${MACHINE_NAME}"
[ -n "${INST_ID}" ] && [ -n "${INST_IP}" ] || die "Could not resolve instance '${MACHINE_NAME}' on ${PROVIDER}"
log "Resolved ${MACHINE_NAME}: ID=${INST_ID}, IP=${INST_IP}"

generate_remote_manifest
generalise_remote_vm

log "Exporting zlib-compressed QCOW2 snapshot -> ${OUT_QCOW2}"
driver_export_qcow2 "${INST_ID}" "${INST_IP}" "${OUT_QCOW2}"

[ -s "${OUT_QCOW2}" ] || die "Snapshot file missing or empty: ${OUT_QCOW2}"
log "Verifying QCOW2 structural integrity & generating SHA-256"
qemu-img check "${OUT_QCOW2}" >/dev/null || die "qemu-img check failed on ${OUT_QCOW2}"
sha256sum "${OUT_QCOW2}" > "${OUT_QCOW2}.sha256"

log "Snapshot complete:"
"${PRINTF:-printf}" "  Image:    %s\n" "${OUT_QCOW2}"
"${PRINTF:-printf}" "  Checksum: %s\n" "${OUT_QCOW2}.sha256"
"${PRINTF:-printf}" "  Manifest: %s\n" "${OUT_QCOW2%.qcow2}.manifest"
