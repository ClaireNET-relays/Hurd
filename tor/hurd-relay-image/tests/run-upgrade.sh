#!/bin/sh
# run-upgrade.sh OLD_IMAGE DEBS_DIR — in-place upgrade test, as a VPS would get it:
# boot OLD_IMAGE (virtio-scsi behind a root port), install every .deb in
# DEBS_DIR with hurd-relay-install-debs (copied in if the image predates it),
# reboot, then check root disk, swap, versions, holds, fsck, tor and the
# rump boot warnings. Logs in work/tests/ (L=DIR to change).
. "$(dirname "$0")/common.sh"
OLD=${1:?usage: run-upgrade.sh OLD_IMAGE DEBS_DIR}; DEBS=${2:?usage: run-upgrade.sh OLD_IMAGE DEBS_DIR}
L=${L:-work/tests}; mkdir -p "$L"; vm_quit
echo "=== boot $OLD ($(date -u +%T))"
env SERIAL=1 TEST_DISK=virtio-scsi ./test-image.sh "$OLD" > "$L/upgrade-0.log" 2>&1
echo "    base boot: ok=$(grep -c '^  ok ' "$L/upgrade-0.log") fail=$(grep -c FAIL "$L/upgrade-0.log")"
# test-image.sh's "Hurd update" check reboots the VM about a minute after it ends
sleep 120; wait_up || { echo "FAIL: VM not back after test-image's reboot"; exit 1; }
echo "=== install ($(date -u +%T))"
tar -C overlay -cf - usr/local/sbin/hurd-relay-install-debs | $TSSH 'd=$(mktemp -d); tar -C $d -xf -; sudo install -m 755 $d/usr/local/sbin/hurd-relay-install-debs /usr/local/sbin/; rm -rf $d'
tar -C "$DEBS" -cf - . | $TSSH 'rm -rf /tmp/newdebs; mkdir /tmp/newdebs; tar -C /tmp/newdebs -xf -'
$TSSH 'echo "before: $(dpkg-query -W -f "\${Package} \${Version}  " hurd tor)"; echo "held: $(apt-mark showhold | tr "\n" " ")"'
SER=$(ls -t work/serial-*.log | head -1); LINES=$(wc -l < "$SER")
$TSSH 'sudo /usr/local/sbin/hurd-relay-install-debs /tmp/newdebs'
# dpkg runs detached and reboots when done: wait for the reboot on the serial
# console first, or wait_up can succeed on the old system still installing.
i=0; until tail -n +$((LINES+1)) "$SER" | grep -q 'rebooting Mach'; do
	i=$((i+1)); [ $i -lt 120 ] || { echo "FAIL: no reboot after the install"; exit 1; }; sleep 10; done
sleep 30; wait_up || { echo "FAIL: VM not back after the install's reboot"; exit 1; }; sleep 60
echo "=== after ($(date -u +%T))"
$TSSH 'export LC_ALL=C PATH=$PATH:/sbin:/usr/sbin
echo "--- install log"; sudo grep -E "===|dpkg exit|held:|audit|rebooting|warning|free memory" /var/log/hurd-relay-install.log
echo "--- state"; echo "cmdline: $(cat /proc/cmdline)"; echo "$(sudo vmstat | grep "swap size")"
echo "now: $(dpkg-query -W -f "\${Package} \${Version}  " hurd tor)"; echo "held: $(apt-mark showhold | tr "\n" " ")"
[ -d /run/hurd-relay-upgrade.lock ] && echo "FAIL: lock still present" || echo "lock gone"
pgrep -x tor >/dev/null && echo "tor running" || echo "FAIL: tor not running"
[ -z "$(dpkg --audit 2>&1)" ] && echo "dpkg audit clean" || echo "FAIL: dpkg audit not clean"
sudo grep -h "s2:" /var/log/fsck/checkroot 2>/dev/null | tail -1
sleep 20; sudo -u debian-tor perl -MIO::Socket::UNIX -e "my \$s=IO::Socket::UNIX->new(Peer=>q(/run/tor/control)) or die qq(controlsocket: \$!\n); print \$s qq(PROTOCOLINFO 1\r\n); print qq(controlsocket: ), scalar <\$s>" 2>&1 | grep controlsocket' 2>&1 | tee "$L/upgrade-1.log"
tail -n +$((LINES+1)) "$SER" > "$L/serial-upgrade.log"
echo "after-reboot serial: hwwarn=$(grep -c 'while detecting hardware' "$L/serial-upgrade.log") nochild=$(grep -c 'no matching child' "$L/serial-upgrade.log") waiting=$(grep -c 'waiting for' "$L/serial-upgrade.log")"
vm_halt
echo "=== done $(date -u +%T)"
