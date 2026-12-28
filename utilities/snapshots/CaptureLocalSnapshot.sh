#!/bin/sh
#: Name:        CaptureLocalSnapshot.sh
#: Purpose:     Generates a software manifest, generalises the local VM, remounts the root
#:              disk read-only, and writes a zstd-compressed .qcow2 + .sha256 + .manifest locally.
#: Author:      Peter Winter
#: Date:        28/12/2026
#: Version:     1.0
#:
#: Usage:       CaptureLocalSnapshot.sh --name SNAPSHOT_NAME [--out-dir DIR] [--skip-generalise] [--poweroff]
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

cd /

SNAPSHOT_NAME=""
OUT_DIR="/dev/shm"
SKIP_GENERALISE=0
POWEROFF=0

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }

while [ "$#" -gt 0 ]; do
	case "$1" in
		--name)            [ "$#" -ge 2 ] || die "Missing name"; SNAPSHOT_NAME="$2"; shift 2 ;;
		--out-dir)         [ "$#" -ge 2 ] || die "Missing out-dir"; OUT_DIR="$2"; shift 2 ;;
		--skip-generalise) SKIP_GENERALISE=1; shift 1 ;;
		--poweroff)        POWEROFF=1; shift 1 ;;
		*)                 die "Unknown argument: $1" ;;
	esac
done

[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."
[ -n "${SNAPSHOT_NAME}" ] || die "--name is required"
case "${SNAPSHOT_NAME}" in *[!a-zA-Z0-9._-]*|"") die "Invalid snapshot name: ${SNAPSHOT_NAME}" ;; esac

if ! command -v qemu-img >/dev/null 2>&1; then
	if command -v apt-get >/dev/null 2>&1; then
		log "Installing qemu-utils for qemu-img (zstd)"
		DEBIAN_FRONTEND=noninteractive apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq --no-install-recommends qemu-utils >/dev/null
	fi
fi

for CMD in qemu-img sha256sum awk lsblk df mount; do
	command -v "${CMD}" >/dev/null 2>&1 || die "Missing required tool: ${CMD}"
done

# Auto-detect root block device (/dev/sda on Linode, /dev/vda on Exoscale/DO/Vultr)
ROOT_PART="$(findmnt -n -o SOURCE / 2>/dev/null || "${AWK:-awk}" '$2 == "/" && $1 !~ /^#/ {print $1; exit}' /proc/mounts)"
[ -n "${ROOT_PART}" ] || die "Unable to determine root mount device"
ROOT_DISK="$(lsblk -no PKNAME "${ROOT_PART}" 2>/dev/null | head -n 1 || true)"
if [ -n "${ROOT_DISK}" ]; then
	ROOT_DEV="/dev/${ROOT_DISK}"
else
	ROOT_DEV="${ROOT_PART}"
fi
[ -b "${ROOT_DEV}" ] || die "Resolved root block device is not valid: ${ROOT_DEV}"

# If writing to /dev/shm, expand tmpfs to 80% of system RAM so larger snapshots fit cleanly
if [ "${OUT_DIR}" = "/dev/shm" ]; then
	mount -o remount,size=80% /dev/shm 2>/dev/null || true
fi

"${MKDIR:-mkdir}" -p "${OUT_DIR}"
ROOT_MNT_DEV="$(df -P / | "${AWK:-awk}" 'NR==2 {print $1}')"
OUT_MNT_DEV="$(df -P "${OUT_DIR}" | "${AWK:-awk}" 'NR==2 {print $1}')"
[ "${ROOT_MNT_DEV}" != "${OUT_MNT_DEV}" ] \
	|| die "--out-dir (${OUT_DIR}) is on the root filesystem—use /dev/shm or a separate mounted scratch disk"

FINAL_QCOW="${OUT_DIR}/${SNAPSHOT_NAME}.qcow2"
SHA_FILE="${FINAL_QCOW}.sha256"
MANIFEST_FILE="${OUT_DIR}/${SNAPSHOT_NAME}.manifest"

generate_software_manifest() {
	OS_PRETTY="unknown"
	[ -r /etc/os-release ] && OS_PRETTY="$("${AWK:-awk}" -F= '/^PRETTY_NAME=/ {gsub(/"/, "", $2); print $2; exit}' /etc/os-release)"

	WEBSERVER="none"
	WEBSERVER_VER="none"
	if command -v nginx >/dev/null 2>&1; then
		WEBSERVER="nginx"
		WEBSERVER_VER="$(nginx -v 2>&1 | "${AWK:-awk}" -F/ '{print $2}' | head -n 1)"
	elif command -v apache2 >/dev/null 2>&1; then
		WEBSERVER="apache2"
		WEBSERVER_VER="$(apache2 -v 2>/dev/null | "${AWK:-awk}" -F'[ /]' '/Server version/ {print $4; exit}')"
	elif command -v lighttpd >/dev/null 2>&1; then
		WEBSERVER="lighttpd"
		WEBSERVER_VER="$(lighttpd -v 2>/dev/null | "${AWK:-awk}" -F'[ /]' '{print $2; exit}')"
	fi

	PHP_VER="none"
	PHP_MODULES="none"
	if command -v php >/dev/null 2>&1; then
		PHP_VER="$(php -r 'echo PHP_VERSION;' 2>/dev/null || php -v | "${AWK:-awk}" 'NR==1 {print $2}')"
		PHP_MODULES="$(php -m 2>/dev/null | "${GREP:-grep}" -Ev '^(\[|$)' | tr '\n' ',' | "${SED:-sed}" 's/,$//')"
	fi

	DATABASE="none"
	DATABASE_VER="none"
	if command -v mariadb >/dev/null 2>&1; then
		DATABASE="mariadb"
		DATABASE_VER="$(mariadb --version 2>/dev/null | "${AWK:-awk}" '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+/) {gsub(/,.*/, "", $i); print $i; exit}}')"
	elif command -v mysqld >/dev/null 2>&1; then
		DATABASE="mysql"
		DATABASE_VER="$(mysqld --version 2>/dev/null | "${AWK:-awk}" '{for(i=1;i<=NF;i++) if($i ~ /^[0-9]+\.[0-9]+/) {gsub(/,.*/, "", $i); print $i; exit}}')"
	elif command -v postgres >/dev/null 2>&1; then
		DATABASE="postgresql"
		DATABASE_VER="$(postgres --version 2>/dev/null | "${AWK:-awk}" '{print $3; exit}')"
	fi

	CLOUD_INIT_VER="$(cloud-init --version 2>&1 | "${AWK:-awk}" '{print $NF}' | head -n 1 || printf 'none')"
	WIREGUARD_VER="$(wg --version 2>&1 | "${AWK:-awk}" '{print $2}' | head -n 1 || printf 'none')"
	ENABLED_SERVICES="$(systemctl list-unit-files --type=service --state=enabled --no-legend 2>/dev/null \

		| "${AWK:-awk}" '$1 ~ /^(nginx|apache2|lighttpd|php.*-fpm|mariadb|mysql|postgresql|wg-quick@|haproxy|cloud-init)/ {print $1}' \
		| tr '\n' ',' | "${SED:-sed}" 's/,$//')"

	{
		"${PRINTF:-printf}" "# Wintersys ADT Golden Snapshot Software Manifest\n"
		"${PRINTF:-printf}" "SNAPSHOT_NAME=%s\n" "${SNAPSHOT_NAME}"
		"${PRINTF:-printf}" "CAPTURED_UTC=%s\n" "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
		"${PRINTF:-printf}" "OS=%s\n" "${OS_PRETTY}"
		"${PRINTF:-printf}" "KERNEL=%s\n" "$(uname -r)"
		"${PRINTF:-printf}" "ARCH=%s\n" "$(uname -m)"
		"${PRINTF:-printf}" "WEBSERVER=%s\n" "${WEBSERVER}"
		"${PRINTF:-printf}" "WEBSERVER_VERSION=%s\n" "${WEBSERVER_VER}"
		"${PRINTF:-printf}" "PHP_VERSION=%s\n" "${PHP_VER}"
		"${PRINTF:-printf}" "PHP_MODULES=%s\n" "${PHP_MODULES:-none}"
		"${PRINTF:-printf}" "DATABASE=%s\n" "${DATABASE}"
		"${PRINTF:-printf}" "DATABASE_VERSION=%s\n" "${DATABASE_VER}"
		"${PRINTF:-printf}" "CLOUD_INIT_VERSION=%s\n" "${CLOUD_INIT_VER:-none}"
		"${PRINTF:-printf}" "WIREGUARD_VERSION=%s\n" "${WIREGUARD_VER:-none}"
		"${PRINTF:-printf}" "ENABLED_SERVICES=%s\n" "${ENABLED_SERVICES:-none}"
	} > "${MANIFEST_FILE}"
}

log "1. Generating software manifest (${MANIFEST_FILE})"
generate_software_manifest

if [ "${SKIP_GENERALISE}" -eq 0 ]; then
	GEN_SCRIPT="${HOME}/utilities/snapshots/GeneraliseADTServer.sh"
	[ -x "${GEN_SCRIPT}" ] || die "GeneraliseADTServer.sh not found at ${GEN_SCRIPT}"
	log "2. Generalising server via GeneraliseADTServer.sh"
	"${GEN_SCRIPT}" --yes
fi

log "3. Flushing buffers and remounting root filesystem read-only (${ROOT_DEV})"
sync
if [ -w /proc/sys/kernel/sysrq ] && [ -w /proc/sysrq-trigger ]; then
	"${PRINTF:-printf}" '1\n' > /proc/sys/kernel/sysrq
	"${PRINTF:-printf}" 'u\n' > /proc/sysrq-trigger
	sleep 2
else
	mount -o remount,ro / >/dev/null 2>&1 || true
fi

log "4. Capturing ${ROOT_DEV} into zstd-compressed QCOW2 (${FINAL_QCOW})"
log "4. Capturing ${ROOT_DEV} into compressed QCOW2 (${FINAL_QCOW})"
if qemu-img convert -p -f raw -O qcow2 -c -o compression_type=zstd "${ROOT_DEV}" "${FINAL_QCOW}" 2>/dev/null; then
	log "Captured using zstd QCOW2 compression"
else
	log "zstd compression unavailable or failed; falling back to standard zlib QCOW2 compression"
	"${RM:-rm}" -f "${FINAL_QCOW}"
	qemu-img convert -p -f raw -O qcow2 -c "${ROOT_DEV}" "${FINAL_QCOW}" \
		|| die "qemu-img convert failed with both zstd and zlib"
fi

[ -s "${FINAL_QCOW}" ] || die "Resulting QCOW2 file is empty: ${FINAL_QCOW}"

log "5. Verifying QCOW2 structural integrity & writing SHA-256 checksum"
qemu-img check "${FINAL_QCOW}" >/dev/null || die "qemu-img check failed on ${FINAL_QCOW}"
sha256sum "${FINAL_QCOW}" > "${SHA_FILE}"

log "Local snapshot capture complete:"
"${PRINTF:-printf}" "  Image:    %s\n" "${FINAL_QCOW}"
"${PRINTF:-printf}" "  Checksum: %s\n" "${SHA_FILE}"
"${PRINTF:-printf}" "  Manifest: %s\n" "${MANIFEST_FILE}"

if [ "${POWEROFF}" -eq 1 ]; then
	if [ -w /proc/sysrq-trigger ]; then
		"${PRINTF:-printf}" 'o\n' > /proc/sysrq-trigger
	else
		poweroff -f
	fi
fi
