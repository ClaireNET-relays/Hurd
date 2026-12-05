#!/bin/sh
# deploy.sh [--no-reboot] USER@HOST DEBS_DIR — update held packages on a live relay.
# Copies DEBS_DIR/*.deb to the relay and runs hurd-relay-install-debs there
# (stops tor, pauses the watchdog, dpkg detached, re-hold, reboot). Then waits
# for it to come back and prints what the boot checks need: root disk, swap,
# versions, holds, tor bootstrap and reachability.
# KNOWN_HOSTS=FILE to use a separate known_hosts. Test the same debs with
# run-upgrade.sh first; on 2026-12-01 a plain dpkg -i under load hung a VPS.
. "$(dirname "$0")/common.sh"
NR=; [ "${1:-}" = --no-reboot ] && { NR=--no-reboot; shift; }
DEST=${1:?usage: deploy.sh [--no-reboot] USER@HOST DEBS_DIR}; DEBS=${2:?usage: deploy.sh [--no-reboot] USER@HOST DEBS_DIR}
RSSH="ssh -o ConnectTimeout=20 -o ServerAliveInterval=15 ${KNOWN_HOSTS:+-o UserKnownHostsFile=$KNOWN_HOSTS} $DEST"
try() { i=0; until "$@"; do i=$((i+1)); [ $i -lt 8 ] || return 1; sleep 15; done; }   # sshd MaxStartups drops some connects
echo "=== $(date -u +%T) copy $(ls "$DEBS"/*.deb | wc -l) debs to $DEST:/var/tmp/deploy-debs"
try sh -c "tar -C '$DEBS' -cf - . | $RSSH 'rm -rf /var/tmp/deploy-debs && mkdir /var/tmp/deploy-debs && tar -C /var/tmp/deploy-debs -xf - && cd /var/tmp/deploy-debs && sha256sum *.deb'" || exit 1
echo "    (compare with: cd $DEBS && sha256sum *.deb)"
echo "=== $(date -u +%T) install"
try $RSSH "sudo -n /usr/local/sbin/hurd-relay-install-debs $NR /var/tmp/deploy-debs" || { echo "FAIL: could not start the install"; exit 1; }
if [ -z "$NR" ]; then
	sleep 90
	i=0; until $RSSH true 2>/dev/null; do i=$((i+1)); [ $i -lt 30 ] || { echo "FAIL: not back after ~9 min; check the console (Ctrl+Alt+D for KDB)"; exit 1; }; sleep 15; done
	echo "=== $(date -u +%T) back"; sleep 60
else
	sleep 60
fi
try $RSSH 'export LC_ALL=C PATH=$PATH:/sbin:/usr/sbin; uptime; cat /proc/cmdline; sudo -n vmstat | grep -E "^size|swap size"
sudo -n grep -E "===|dpkg exit|held:|audit|rebooting|tor started" /var/log/hurd-relay-install.log | tail -6
dpkg-query -W -f "\${Package} \${Version}\n" hurd tor
sudo -n grep -E "Bootstrapped 100|reachable from the outside" /var/log/tor/notices.log | tail -2 | cut -c1-110'
