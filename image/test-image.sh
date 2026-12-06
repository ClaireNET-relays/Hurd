#!/bin/sh
# test-image.sh — boot a built hurd-relay image in QEMU with a test config and check it.
#
#   ./test-image.sh out/hurd-relay-amd64-*.img.xz [config-file]
#   TOR_DATA=DIR ./test-image.sh ...   also restore a relay identity from DIR
#                                       (install-image.sh --tor-data) and check it
#   TEST_DISK=virtio-scsi|virtio-blk    boot from modern-only virtio-scsi (sd0) or
#                                       virtio-blk (ld0) behind a PCIe root port,
#                                       like a q35 VPS (default: sata, wd0)
#   ROOTPORT=0|1 ...                    put the disk controller on PCI bus 0 (0) or
#                                       behind a PCIe root port (1). Default: 1 for
#                                       virtio, 0 for sata (q35's built-in AHCI);
#                                       sata with 1 adds an AHCI behind a root port
#   NIC_ROOTPORT=1 ...                  put the e1000 behind its own PCIe root port
#   TEST_NIC=virtio-net ...             use a virtio-net NIC instead of the e1000
#                                       (experimental; needs an image whose rumpnet has vioif)
#                                       (default 0: PCI bus 0)
#   SERIAL=1 ...                        kernel console on serial (console=com0), logged
#                                       to work/serial-<TEST_DISK>-rp<ROOTPORT>.log
#   ROOT_DISK=wd0|sd0|ld0 ...           the root disk name install-image.sh sets
#                                       (default: the one TEST_DISK gives)
#   EXPECT_DISK=wd0|sd0|ld0 ...         the disk the boot must end up on (default:
#                                       the one TEST_DISK gives); e.g.
#                                       ROOT_DISK=sd0 EXPECT_DISK=wd0 tests the fallback
#
# Without a config file it writes one: static IP (QEMU user-net addresses), a
# throwaway admin key, nickname HurdRelayTest and PublishServerDescriptor 0, so
# the test relay never uploads a descriptor, even on a host whose port 9001 is
# reachable from outside (QEMU user networking alone only usually prevents it).
# Ends with a RESULT line and exits non-zero if any check failed. Leaves the VM
# running for inspection; stop it with: ssh in and "sudo halt", then
# echo quit | nc -q1 -U work/test-monitor.sock (a bare quit is a power cut).
# The next run stops it first.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$HERE/work
XZ=${1:?usage: $0 image.img.xz [config]}
CONF=${2:-}
SSH_PORT=${SSH_PORT:-2224}
MON=$WORK/test-monitor.sock
mkdir -p "$WORK"
# Stop the VM a previous run left running: it holds SSH_PORT and this run
# rewrites its disk image.
if [ -S "$MON" ] && echo quit | nc -q1 -U "$MON" >/dev/null 2>&1; then
	echo "stopped the previous test VM"; sleep 2
fi

IMG=$WORK/test.img
TOR_DATA=${TOR_DATA:-}
TEST_DISK=${TEST_DISK:-sata}
case "$TEST_DISK" in sata) ROOTPORT=${ROOTPORT:-0} ;; *) ROOTPORT=${ROOTPORT:-1} ;; esac
DRIVE="-drive file=$IMG,format=raw,cache=writeback,if=none,id=d0"
case "$ROOTPORT" in
	0) BUS=pcie.0; RP= ;;
	1) BUS=rp1; RP="-device pcie-root-port,id=rp1,chassis=1" ;;
	*) echo "ROOTPORT must be 0 or 1"; exit 2 ;;
esac
case "$TEST_DISK" in
	sata) if [ "$ROOTPORT" = 0 ]; then DISKARGS="-drive file=$IMG,format=raw,cache=writeback"
	      else DISKARGS="$DRIVE $RP -device ich9-ahci,id=ahci1,bus=$BUS -device ide-hd,drive=d0,bus=ahci1.0"; fi
	      dflt=wd0 ;;
	virtio-scsi) DISKARGS="$DRIVE $RP \
		-device virtio-scsi-pci,id=scsi0,bus=$BUS,disable-legacy=on,disable-modern=off \
		-device scsi-hd,drive=d0,bus=scsi0.0"; dflt=sd0 ;;
	virtio-blk) DISKARGS="$DRIVE $RP \
		-device virtio-blk-pci,drive=d0,bus=$BUS,disable-legacy=on,disable-modern=off"; dflt=ld0 ;;
	*) echo "TEST_DISK must be sata, virtio-scsi or virtio-blk"; exit 2 ;;
esac
case "${TEST_NIC:-e1000}" in
	e1000) NICDEV=e1000 ;;
	virtio-net) NICDEV=virtio-net-pci ;;
	*) echo "TEST_NIC must be e1000 or virtio-net"; exit 2 ;;
esac
case "${NIC_ROOTPORT:-0}" in
	0) NICARGS="-device $NICDEV,netdev=n0" ;;
	1) NICARGS="-device pcie-root-port,id=rp2,chassis=2 -device $NICDEV,netdev=n0,bus=rp2" ;;
	*) echo "NIC_ROOTPORT must be 0 or 1"; exit 2 ;;
esac
SERIALARGS=
if [ "${SERIAL:-0}" = 1 ]; then
	SERIALLOG=$WORK/serial-$TEST_DISK-rp$ROOTPORT.log
	rm -f "$SERIALLOG"; SERIALARGS="-serial file:$SERIALLOG"
fi
export ROOT_DISK=${ROOT_DISK:-$dflt}
EXPECT_DISK=${EXPECT_DISK:-$dflt}

rm -f "$WORK/test_key" "$WORK/test_key.pub" "$WORK/test_known_hosts"
ssh-keygen -q -t ed25519 -N '' -C hurd-relay-test -f "$WORK/test_key"
if [ -z "$CONF" ]; then
	CONF=$WORK/test.conf
	cat > "$CONF" <<EOF
HOSTNAME=hurdtest
NET=static
ADDRESS=10.0.2.15/24
GATEWAY=10.0.2.2
DNS=10.0.2.3
ADMIN_USER=tester
ADMIN_SSH_KEY="$(cat "$WORK/test_key.pub")"
TOR_NICKNAME=HurdRelayTest
TOR_CONTACT="email:test[]example.invalid"
TOR_EXTRA_CONFIG="PublishServerDescriptor 0"
EOF
fi
# The real install path: install-image.sh puts the config (and any tor data)
# into the image.
rm -f "$IMG"
"$HERE/install-image.sh" ${TOR_DATA:+--tor-data "$TOR_DATA"} "$XZ" "$CONF" --output "$IMG" \
	|| { echo "install-image.sh failed"; exit 1; }
START=$(/sbin/sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
FS="$IMG?offset=$((START * 512))"
FP=
[ -z "$TOR_DATA" ] || FP=$(openssl rsa -in "$TOR_DATA/keys/secret_id_key" -RSAPublicKey_out -outform DER 2>/dev/null \
	| sha1sum | cut -c1-40 | tr a-f A-F)
# SERIAL=1: add console=com0 to the gnumach lines of grub.cfg in the test copy
if [ -n "$SERIALARGS" ]; then
	/sbin/debugfs -R "cat /boot/grub/grub.cfg" "$FS" 2>/dev/null \
		| sed 's#^\([[:space:]]*multiboot[[:space:]][[:space:]]*[^[:space:]]*gnumach[^[:space:]]*\)#\1 console=com0#' > "$WORK/grub.cfg.$$"
	grep -q 'gnumach[^[:space:]]* console=com0' "$WORK/grub.cfg.$$" || { echo "could not add console=com0 to grub.cfg"; exit 1; }
	printf 'rm /boot/grub/grub.cfg\nwrite %s /boot/grub/grub.cfg\nsif /boot/grub/grub.cfg mode 0100444\nsif /boot/grub/grub.cfg uid 0\nsif /boot/grub/grub.cfg gid 0\n' "$WORK/grub.cfg.$$" \
		| /sbin/debugfs -w -f - "$FS" >/dev/null 2>&1
	rm -f "$WORK/grub.cfg.$$"
	echo "serial console log: $SERIALLOG"
fi
# TEST_FIRSTBOOT=FILE: test a changed first-boot script without rebuilding the image
if [ -n "${TEST_FIRSTBOOT:-}" ]; then
	/sbin/debugfs -w -f - "$FS" >/dev/null 2>&1 <<EOF2
rm /usr/local/sbin/hurd-relay-firstboot
write $TEST_FIRSTBOOT /usr/local/sbin/hurd-relay-firstboot
sif /usr/local/sbin/hurd-relay-firstboot mode 0100755
sif /usr/local/sbin/hurd-relay-firstboot uid 0
sif /usr/local/sbin/hurd-relay-firstboot gid 0
EOF2
	echo "using first-boot script $TEST_FIRSTBOOT"
fi

rm -f "$MON"
qemu-system-x86_64 -enable-kvm -M q35 -cpu host -smp 1 -m 1G \
	$DISKARGS $SERIALARGS \
	-netdev user,id=n0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22 $NICARGS \
	-display none -vga std -monitor unix:"$MON",server,nowait -daemonize
echo "booting test image on $TEST_DISK (ROOTPORT=$ROOTPORT), root disk set to $ROOT_DISK, expecting $EXPECT_DISK (ssh on port $SSH_PORT)"
sleep 45
SSH="ssh -p $SSH_PORT -i $WORK/test_key -o UserKnownHostsFile=$WORK/test_known_hosts \
	-o StrictHostKeyChecking=no -o BatchMode=yes -o ConnectTimeout=10 tester@127.0.0.1"
i=0; until $SSH true 2>/dev/null; do
	i=$((i + 1)); [ $i -lt 20 ] || { echo "FAIL: admin could not log in"; exit 1; }; sleep 10
done
echo "admin login OK"
sleep 30   # let tor bootstrap
$SSH "sh -s $EXPECT_DISK $FP" <<'EOF'
export LC_ALL=C
DISKX=$1 FP=${2:-}
NFAIL=0
ok() { echo "  ok   $*"; }
bad() { echo "  FAIL $*"; NFAIL=$((NFAIL + 1)); }
chk() { d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }
cat /etc/hurd-relay-release
echo "--- firstboot log"; sudo cat /var/log/hurd-relay-firstboot.log
echo "--- checks"
chk "booted from $DISKX"              grep -q "root=part:2:device:$DISKX" /proc/cmdline
chk "fstab root and swap on $DISKX"   sh -c "grep -q '^/dev/${DISKX}s2[[:space:]]' /etc/fstab && grep -q '^/dev/${DISKX}s1[[:space:]]' /etc/fstab"
chk "grubenv hurd_disk=$DISKX"        sh -c "grub-editenv /boot/grub/grubenv list | grep -qx hurd_disk=$DISKX"
chk "swap active"                     sh -c 'free | awk "/^Swap:/ {exit !(\$2 > 0)}"'
case "$(dpkg-query -W -f '${Version}' hurd)" in *virtio*)
chk "virtio packages on hold"   sh -c 'apt-mark showhold | grep -qx hurd && apt-mark showhold | grep -qx librumpdev-disk0'
chk "hurd and rump libs are the virtio builds" sh -c '[ -z "$(dpkg-query -W -f "\${Package} \${Version}\n" hurd hurd-libs0.3 librump0 librumpdev-disk0 librumpdev-pci0 2>/dev/null | grep -v "~virtio")" ]' ;;
esac
chk "hostname is hurdtest"            test "$(hostname)" = hurdtest
chk "static address in interfaces"    grep -q "address 10.0.2.15" /etc/network/interfaces
chk "no dhclient running"             sh -c '! pgrep dhclient'
chk "DNS resolves"                    getent hosts deb.debian.org
chk "passwordless sudo"               sudo -n true
chk "sudo group needs a password"     sh -c 'sudo grep -qP "^%sudo\tALL=\(ALL:ALL\) ALL$" /etc/sudoers'
chk "config file shredded"            test ! -e /hurd-relay.conf
chk "root password locked"            sh -c 'sudo grep -q "^root:!" /etc/shadow'
chk "no demo user"                    sh -c '! id demo'
chk "fresh SSH host key exists"       test -s /etc/ssh/ssh_host_ed25519_key.pub
chk "sshd: no passwords"              sh -c 'sudo sshd -T | grep -qix "passwordauthentication no"'
chk "sshd: no root"                   sh -c 'sudo sshd -T | grep -qix "permitrootlogin no"'
chk "ntpdate cron installed"          test -s /etc/cron.d/hurd-relay-ntpdate
chk "tor running"                     pgrep -x tor
chk "torrc nickname"                  grep -q "^Nickname *HurdRelayTest" /etc/tor/torrc
chk "tor bootstrapped (waits up to 3 min)" sh -c 'for i in $(seq 18); do sudo grep -q "Bootstrapped 100%" /var/log/tor/notices.log && exit 0; sleep 10; done; exit 1'
chk "tor generated relay identity"    sudo test -s /var/lib/tor/fingerprint
if [ -n "$FP" ]; then
echo "--- restored identity"
chk "relay fingerprint is the restored one ($FP)" sudo grep -q " $FP\$" /var/lib/tor/fingerprint
chk "restored keys owned by debian-tor, mode 600" sh -c '[ -z "$(sudo find /var/lib/tor/keys -type f ! \( -user debian-tor -perm 600 \))" ]'
chk "restored state in place"        sudo test -s /var/lib/tor/state
chk "restore folder removed"         test ! -e /hurd-relay-tor
chk "firstboot logged the restore"   sudo grep -q "restored tor relay identity" /var/log/hurd-relay-firstboot.log
fi
chk "tor has GeoIP database"          sh -c "! sudo grep -q \"no GeoIP database\" /var/log/tor/notices.log"
echo "--- maintenance"
chk "weekly upgrade cron (random time)" grep -Eq '^[0-9]+ [0-9]+ \* \* [0-6] root /usr/local/sbin/hurd-relay-upgrade$' /etc/cron.d/hurd-relay-upgrade
chk "watchdog cron installed"         test -s /etc/cron.d/hurd-relay-watchdog
chk "desktop/X/compilers removed"     sh -c '! dpkg -s emacs-gtk xserver-xorg-core gcc >/dev/null 2>&1'
chk "trimmed: no gdb/perl/man-db/binutils" sh -c '! dpkg -s gdb perl man-db binutils libc0.3-dbg >/dev/null 2>&1'
chk "nothing left to autoremove"      sh -c '! apt-get -s autoremove | grep -q ^Remv'
chk "docs excluded, copyright kept"   sh -c 'test -s /usr/share/doc/tor/copyright && test ! -e /usr/share/doc/tor/README && test -z "$(ls /usr/share/man)"'
chk "audit script runs on perl-base"  sh -c 'perl -MIO::Socket::INET -e 1'
echo "  root fs used: $(df -h / | awk 'NR==2 {print $3}')"
chk "logrotate config valid"          sudo logrotate -d /etc/logrotate.conf
sudo logrotate -f /etc/logrotate.d/tor; sleep 5
chk "tor log rotated"                 sudo test -s /var/log/tor/notices.log.1
chk "tor reopened log after rotation" sudo grep -q "opening new log file" /var/log/tor/notices.log
tp=$(pgrep -x tor); sp=$(pgrep -x sshd | head -1)
sudo hurd-relay-upgrade --simulate "libssl3t64"; sleep 15
chk "library update restarts tor"     sh -c "pgrep -x tor >/dev/null && [ \"\$(pgrep -x tor)\" != $tp ]"
chk "library update restarts sshd"    sh -c "[ \"\$(pgrep -x sshd | head -1)\" != $sp ]"
sudo hurd-relay-upgrade --simulate "hurd"
chk "Hurd update schedules a reboot"  sudo grep -q "kernel/Hurd/libc changed: rebooting" /var/log/hurd-relay-upgrade.log
sudo /etc/init.d/tor stop >/dev/null 2>&1; sudo hurd-relay-watchdog; sleep 5
chk "watchdog restarts a dead tor"    pgrep -x tor
chk "watchdog writes a stats line"   sh -c 'tail -1 /var/log/hurd-relay-stats.log | grep -q "free=.* tor="'
chk "install-debs script present"     test -x /usr/local/sbin/hurd-relay-install-debs
sleep 20
chk "tor control port on loopback"    perl -MIO::Socket::INET -e 'exit !IO::Socket::INET->new(PeerAddr => "127.0.0.1", PeerPort => 9051, Timeout => 5)'
sudo hurd-relay-watchdog
chk "stats line counts tor's conns"   sh -c 'tail -1 /var/log/hurd-relay-stats.log | grep -Eq "orconns=[0-9]+"'
echo "--- real upgrade run"
sudo hurd-relay-upgrade; echo "exit $?"; sudo tail -4 /var/log/hurd-relay-upgrade.log
echo "--- listening (expect 22 9001)"; perl /usr/local/sbin/hurd-relay-audit 10.0.2.15 2>/dev/null
echo "--- clock offset"; sudo ntpdate -q pool.ntp.org 2>&1 | tail -1
echo "--- memory"; free -m | sed -n 2p
echo "--- tor log"; sudo tail -5 /var/log/tor/notices.log | cut -c21-
if [ $NFAIL = 0 ]; then echo "RESULT: all checks ok"; else echo "RESULT: $NFAIL check(s) failed"; exit 1; fi
EOF
