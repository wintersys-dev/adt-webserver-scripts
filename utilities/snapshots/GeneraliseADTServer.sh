#!/bin/sh
#: Name:        GeneraliseADTServer.sh
#: Purpose:     Hardens and scrubs a Wintersys ADT target server into a safe, credential-free golden image.
#: Author:      Peter Winter
#: Date:        29/12/2026
#: Version:     2.6
set -eu
umask 022

if [ -r /home/homedir.dat ]; then
	HOME="$("${CAT:-cat}" /home/homedir.dat)"
	[ -r "${HOME}/utilities/config/Environment.sh" ] && . "${HOME}/utilities/config/Environment.sh"
else
	HOME="/root"
fi

cd /
USERDEL="${USERDEL:-$(command -v userdel 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/userdel')}"
USERMOD="${USERMOD:-$(command -v usermod 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/usermod')}"
BLKID="${BLKID:-$(command -v blkid 2>/dev/null || "${PRINTF:-printf}" '/usr/sbin/blkid')}"
SYNC="${SYNC:-$(command -v sync 2>/dev/null || "${PRINTF:-printf}" '/usr/bin/sync')}"

FORCE=0; POWEROFF=0
while [ "$#" -gt 0 ]; do
	case "$1" in
		-y|--yes)   FORCE=1; shift ;;
		--poweroff) POWEROFF=1; shift ;;
		*)          "${PRINTF:-printf}" "ERROR: Unknown argument: %s\n" "$1" >&2; exit 1 ;;
	esac
done

die() { "${PRINTF:-printf}" "ERROR: %s\n" "$*" >&2; exit 1; }
log() { "${PRINTF:-printf}" "\n==> %s\n" "$*"; }
[ "$("${ID:-id}" -u)" -eq 0 ] || die "Run as root."

if [ "${FORCE}" -eq 0 ]; then
	"${PRINTF:-printf}" "WARNING: Wipe webroot, purge DBs, scrub credentials/keys, and lock root? [y/N]: "
	read -r CONFIRM
	case "${CONFIRM}" in y|Y|yes|YES) ;; *) exit 0 ;; esac
fi

log "1. Stopping services"
for SVC in nginx apache2 lighttpd mariadb mysql postgresql cron; do
	"${SYSTEMCTL:-systemctl}" stop "${SVC}" >/dev/null 2>&1 || true
done
"${SYSTEMCTL:-systemctl}" list-units --type=service --state=running --no-legend 2>/dev/null | "${AWK:-awk}" '$1 ~ /^(php.*-fpm|postgresql@)/ {print $1}' | while IFS= read -r UNIT
do 
[ -n "${UNIT}" ] && "${SYSTEMCTL:-systemctl}" stop "${UNIT}" >/dev/null 2>&1 || true
done

log "2. Purging & re-initializing clean databases"
for M_DATA in /var/lib/mysql /opt/mariadb/data /opt/mysql/data; do
	if [ -d "${M_DATA}" ]; then
		"${FIND:-find}" "${M_DATA}" -mindepth 1 -maxdepth 1 -exec "${RM:-rm}" -rf {} + 2>/dev/null || true
		if command -v mariadb-install-db >/dev/null 2>&1; then mariadb-install-db --user=mysql --datadir="${M_DATA}" >/dev/null 2>&1 || true
		elif command -v mysql_install_db >/dev/null 2>&1; then mysql_install_db --user=mysql --datadir="${M_DATA}" >/dev/null 2>&1 || true
		elif command -v mysqld >/dev/null 2>&1; then mysqld --initialize-insecure --user=mysql --datadir="${M_DATA}" >/dev/null 2>&1 || true; fi
		"${CHOWN:-chown}" -R mysql:mysql "${M_DATA}" 2>/dev/null || true
	fi
done

if command -v initdb >/dev/null 2>&1 || [ -d /usr/lib/postgresql ]; then
	INITDB_BIN="$(command -v initdb 2>/dev/null || "${FIND:-find}" /usr/lib/postgresql -name initdb 2>/dev/null | sort -V | tail -n 1 || true)"
	for PG_BASE in /var/lib/postgresql /opt/postgresql/data; do
		if [ -d "${PG_BASE}" ]; then
			for VER_DIR in /var/lib/postgresql/*; do
				[ -d "${VER_DIR}/main" ] || continue
				"${FIND:-find}" "${VER_DIR}/main" -mindepth 1 -maxdepth 1 -exec "${RM:-rm}" -rf {} + 2>/dev/null || true
				[ -n "${INITDB_BIN}" ] && su - postgres -c "${INITDB_BIN} -D '${VER_DIR}/main' --auth-local=peer --auth-host=scram-sha-256" >/dev/null 2>&1 || true
			done
		fi
	done
fi

log "3. Scrubbing webroot, /root, /home, TLS, cron & ADT state"
unset HISTFILE
[ -d /var/www/html ] && "${FIND:-find}" /var/www/html -mindepth 1 -maxdepth 1 -exec "${RM:-rm}" -rf {} + 2>/dev/null || true
"${FIND:-find}" /root -mindepth 1 -maxdepth 1 -exec "${RM:-rm}" -rf {} + 2>/dev/null || true
[ -d /etc/skel ] && { "${CP:-cp}" -a /etc/skel/. /root/ 2>/dev/null || true; "${CHOWN:-chown}" -R root:root /root; "${CHMOD:-chmod}" 700 /root; }

# Preserve installed software markers (filenames only, no secrets or user paths)
: > /etc/wintersys-installedsoftware.manifest
for USER_DIR in /home/*; do
	[ -d "${USER_DIR}/runtime/installedsoftware" ] || continue
	"${FIND:-find}" "${USER_DIR}/runtime/installedsoftware" -maxdepth 1 -type f ! -name 'Readme.md' -exec basename {} \; >> /etc/wintersys-installedsoftware.manifest
done
"${CHMOD:-chmod}" 644 /etc/wintersys-installedsoftware.manifest


for USER_DIR in /home/*; do
	[ -e "${USER_DIR}" ] || continue
	USER_NAME="$(basename "${USER_DIR}")"
	"${USERMOD}" -p '!' "${USER_NAME}" >/dev/null 2>&1 || true
	"${USERDEL}" -r -f "${USER_NAME}" >/dev/null 2>&1 || "${RM:-rm}" -rf "${USER_DIR}"
done

"${RM:-rm}" -rf /etc/letsencrypt/* /var/backups/* /var/mail/* /var/spool/mail/*
"${RM:-rm}" -f /etc/nginx/sites-enabled/* /etc/apache2/sites-enabled/* /etc/lighttpd/conf-enabled/*
"${RM:-rm}" -f /var/spool/cron/crontabs/* /etc/profile.d/*wintersys* /etc/wintersys*
[ -d /etc/ssl/private ] && "${FIND:-find}" /etc/ssl/private -mindepth 1 ! -name 'ssl-cert-snakeoil.key' -exec "${RM:-rm}" -rf {} + 2>/dev/null || true

log "4. Locking root & enforcing key-only SSH"
"${USERMOD}" -p '!' root >/dev/null 2>&1 || true
if [ -d /etc/ssh/sshd_config.d ]; then
	"${CAT:-cat}" > /etc/ssh/sshd_config.d/99-wintersys-hardening.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
ChallengeResponseAuthentication no
PermitRootLogin prohibit-password
PubkeyAuthentication yes
EOF
	"${CHMOD:-chmod}" 644 /etc/ssh/sshd_config.d/99-wintersys-hardening.conf
fi

log "5. Resetting cloud-init, fstab UUID, GRUB, network & logs"
if command -v cloud-init >/dev/null 2>&1; then
	"${MKDIR:-mkdir}" -p /etc/cloud/cloud.cfg.d
	"${FIND:-find}" /etc/cloud/cloud.cfg.d -mindepth 1 -maxdepth 1 ! -name '05_logging.cfg' -exec "${RM:-rm}" -rf {} + 2>/dev/null || true
	"${CAT:-cat}" > /etc/cloud/cloud.cfg.d/99-wintersys-multicloud.cfg <<'EOF'
preserve_hostname: false
manage_etc_hosts: true
EOF
fi

ROOT_DEV="$("${AWK:-awk}" '$2 == "/" && $1 !~ /^#/ {print $1; exit}' /etc/fstab || true)"
if [ -n "${ROOT_DEV}" ]; then
	case "${ROOT_DEV}" in UUID=*) ;; *)
		ROOT_UUID="$("${BLKID}" -s UUID -o value "${ROOT_DEV}" 2>/dev/null || true)"
		[ -n "${ROOT_UUID}" ] && "${SED:-sed}" -i "s|^${ROOT_DEV}[[:space:]]|UUID=${ROOT_UUID} |" /etc/fstab ;;
	esac
fi

[ -d /etc/default/grub.d ] && "${FIND:-find}" /etc/default/grub.d -type f -exec "${SED:-sed}" -i 's/^GRUB_DISABLE_LINUX_UUID=true/GRUB_DISABLE_LINUX_UUID=false/' {} + 2>/dev/null || true
if [ -f /etc/default/grub ]; then
	"${SED:-sed}" -i 's/^GRUB_DISABLE_LINUX_UUID=true/GRUB_DISABLE_LINUX_UUID=false/' /etc/default/grub
	if ! "${GREP:-grep}" -q 'net.ifnames=0' /etc/default/grub; then
		"${SED:-sed}" -i 's/^GRUB_CMDLINE_LINUX="\([^"]*\)"/GRUB_CMDLINE_LINUX="\1 net.ifnames=0 biosdevname=0"/' /etc/default/grub
		"${SED:-sed}" -i 's/GRUB_CMDLINE_LINUX=" /GRUB_CMDLINE_LINUX="/' /etc/default/grub
	fi
fi
command -v update-grub >/dev/null 2>&1 && update-grub >/dev/null 2>&1 || true

[ -d /etc/netplan ] && "${FIND:-find}" /etc/netplan -mindepth 1 -maxdepth 1 -name '*.yaml' -exec "${RM:-rm}" -f {} + 2>/dev/null || true
[ -d /etc/network/interfaces.d ] && "${FIND:-find}" /etc/network/interfaces.d -mindepth 1 -maxdepth 1 -exec "${RM:-rm}" -f {} + 2>/dev/null || true
"${RM:-rm}" -f /etc/udev/rules.d/70-persistent-net.rules
"${RM:-rm}" -rf /var/lib/dhcp/* /var/lib/NetworkManager/*.lease
command -v ufw >/dev/null 2>&1 && ufw --force reset >/dev/null 2>&1 || true

: > /etc/machine-id
[ -f /var/lib/dbus/machine-id ] && { "${RM:-rm}" -f /var/lib/dbus/machine-id; "${LN:-ln}" -sf /etc/machine-id /var/lib/dbus/machine-id; }
"${RM:-rm}" -f /etc/ssh/ssh_host_*
"${RM:-rm}" -rf /tmp/* /var/tmp/* /var/cache/apt/archives/*.deb /var/lib/apt/lists/*
"${RM:-rm}" -rf /var/log/journal/* /run/log/journal/* /root/.mysql_history /root/.psql_history
"${FIND:-find}" /var/log -type f -exec truncate -s 0 {} + 2>/dev/null || true
command -v cloud-init >/dev/null 2>&1 && { cloud-init clean --logs --seed >/dev/null 2>&1 || "${RM:-rm}" -rf /var/lib/cloud/*; }

log "6. Security audit & zero-fill"
[ -z "$("${AWK:-awk}" -F: '$2 !~ /^(\*|!)/ {print $1}' /etc/shadow 2>/dev/null || true)" ] || die "Unlocked accounts remain"
[ -z "$("${FIND:-find}" /var/www/html -mindepth 1 -maxdepth 1 2>/dev/null || true)" ] || die "/var/www/html not empty"
[ -z "$("${FIND:-find}" / -xdev \( -name 'authorized_keys' -o -name 'authorized_keys2' -o -name '.s3cfg' -o -name 'ssh_host_*' \) 2>/dev/null || true)" ] || die "Keys remain"
[ -z "$("${FIND:-find}" /root /home /tmp /var/tmp -maxdepth 3 -name '*.dat' 2>/dev/null || true)" ] || die ".dat files remain"

"${DD:-dd}" if=/dev/zero of=/zero.fill bs=1M >/dev/null 2>&1 || true
"${SYNC}"; "${RM:-rm}" -f /zero.fill; "${SYNC}"
command -v fstrim >/dev/null 2>&1 && fstrim -av >/dev/null 2>&1 || true
"${SYNC}"

log "Security audit PASSED."
[ "${POWEROFF}" -eq 1 ] && "${SYSTEMCTL:-systemctl}" poweroff

