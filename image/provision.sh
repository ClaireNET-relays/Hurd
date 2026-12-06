#!/bin/sh
# provision.sh — runs as root inside the build VM (Debian GNU/Hurd image).
# Installs the relay packages and the hurd-relay overlay, then scrubs every
# per-machine secret so the image can be shared. Expects the overlay unpacked
# at /tmp/overlay.
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
step() { echo "==> $*"; }

step "packages: apt update"
apt-get update -q

step "remove desktop, X and compiler packages (smaller image, fewer sid upgrades)"
PURGE="build-essential cpp cpp-15 cpp-15-x86-64-gnu cpp-x86-64-gnu dpkg-dev \
	emacs emacs-bin-common emacs-common emacs-el emacs-gtk emacsen-common \
	fonts-urw-base35 g++ g++-15 g++-15-x86-64-gnu g++-x86-64-gnu gcc gcc-15 \
	gcc-15-x86-64-gnu gcc-x86-64-gnu hurd-dev libc0.3-dev libgs10 \
	libgs10-common libgs-common libgtk-3-0t64 libgtk-3-common libstdc++-15-dev \
	samba-libs vim vim-runtime x11-apps x11-session-utils x11-utils \
	x11-xkb-utils x11-xserver-utils xorg xorg-docs-core xserver-common \
	xserver-xorg xserver-xorg-core xserver-xorg-input-all \
	xserver-xorg-input-kbd xserver-xorg-input-kbd-doc xserver-xorg-input-mouse \
	xserver-xorg-input-synaptics xserver-xorg-legacy xserver-xorg-video-all \
	xserver-xorg-video-fbdev xserver-xorg-video-vesa"
PURGE=$(dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' $PURGE 2>/dev/null | awk '/^ii/ {print $2}')
[ -z "$PURGE" ] || apt-get -y -q purge --autoremove $PURGE

step "packages: full upgrade to current sid"
apt-get -y -q -o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold full-upgrade

step "packages: relay"
apt-get install -y -q --no-install-recommends \
	-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold \
	tor tor-geoipdb nyx ntpdate sudo cron logrotate
if ls /tmp/debs/*.deb >/dev/null 2>&1; then
	step "packages: local .debs over Debian's ($(cd /tmp/debs && echo *.deb))"
	# Local builds win even when Debian's version sorts higher (e.g. Debian's
	# hurd -5 vs our -5~virtio11); they are held below.
	apt-get install -y -q --no-install-recommends --allow-downgrades \
		-o Dpkg::Options::=--force-confdef -o Dpkg::Options::=--force-confold /tmp/debs/*.deb
fi
# Debian's Hurd image gives the whole sudo group passwordless root; restore the
# stock rule. hurd-relay-firstboot grants NOPASSWD only when no password is set.
sed -i 's/^%sudo[[:space:]].*/%sudo\tALL=(ALL:ALL) ALL/' /etc/sudoers
visudo -c >/dev/null
step "packages: trim to what the relay needs"
# Everything not in KEEP (or needed by it, or Essential) is marked automatic and
# autoremoved: leftovers from the base image and from the upgrade (old perl and
# python, desktop libraries, gdb and debug symbols, man-db, binutils...).
# apt is told not to treat Suggests as reasons to keep, or to install
# Recommends; the weekly upgrade autoremoves with the same rules.
cat > /etc/apt/apt.conf.d/90hurd-relay <<'EOF'
// hurd-relay: keep the system minimal
APT::Install-Recommends "false";
APT::AutoRemove::SuggestsImportant "false";
EOF
KEEP="tor tor-geoipdb nyx ntpdate sudo cron logrotate openssh-server openssh-client \
	isc-dhcp-client ifupdown netbase hurd gnumach-image-1-amd64 netdde grub-pc \
	sysvinit-core bf-utf-source console-setup keyboard-configuration \
	debian-ports-archive-keyring ca-certificates apt adduser passwd perl-base \
	e2fsprogs bsdutils base-opensysusers wtmpdb libpam-wtmpdb inetutils-syslogd \
	inetutils-ping less nano procps wget"
dpkg-query -W -f '${db:Status-Abbrev} ${Package}\n' | awk '/^ii/ {print $2}' | xargs apt-mark auto >/dev/null
apt-mark manual $KEEP >/dev/null
apt-get -y -q autoremove --purge

step "docs, man pages and translations: remove, and keep dpkg from installing them"
cat > /etc/dpkg/dpkg.cfg.d/90hurd-relay-nodoc <<'EOF'
# hurd-relay: no docs, man pages or translations (copyright files are kept)
path-exclude /usr/share/doc/*
path-include /usr/share/doc/*/copyright
path-exclude /usr/share/man/*
path-exclude /usr/share/info/*
path-exclude /usr/share/locale/*
path-include /usr/share/locale/locale.alias
path-exclude /usr/share/lintian/*
EOF
find /usr/share/doc -mindepth 1 ! -type d ! -name copyright -delete
find /usr/share/doc -mindepth 1 -type d -empty -delete
rm -rf /usr/share/man/* /usr/share/info/* /usr/share/lintian/* /var/cache/man
find /usr/share/locale -mindepth 1 -maxdepth 1 ! -name locale.alias -exec rm -rf {} +

for p in tor tor-geoipdb openssh-server sudo cron ntpdate logrotate nyx perl-base nano debian-ports-archive-keyring inetutils-syslogd bf-utf-source; do
	dpkg-query -W -f '${db:Status-Abbrev}' "$p" 2>/dev/null | grep -q '^ii' || { echo "lost $p"; exit 1; }
done
# tor is enabled by hurd-relay-firstboot once a config exists
/etc/init.d/tor stop >/dev/null 2>&1 || true
update-rc.d tor disable >/dev/null 2>&1


step "overlay"
cp -a /tmp/overlay/. /
chown -R root:root /usr/local/sbin /etc/init.d/hurd-relay-firstboot /etc/init.d/hurd-relay-rootdisk /etc/init.d/hurd-relay-nic \
	/etc/grub.d/01_hurd_relay /etc/grub.d/41_hurd_relay \
	/etc/ssh/sshd_config.d/10-hurd-relay.conf /etc/cron.d/hurd-relay-ntpdate \
	/etc/cron.d/hurd-relay-watchdog /etc/logrotate.d/hurd-relay /hurd-relay.conf.example
chmod 644 /etc/cron.d/hurd-relay-ntpdate /etc/cron.d/hurd-relay-watchdog /etc/logrotate.d/hurd-relay \
	/etc/ssh/sshd_config.d/10-hurd-relay.conf /hurd-relay.conf.example
chmod 755 /usr/local/sbin/hurd-relay-*
logrotate -d /etc/logrotate.conf >/dev/null 2>&1 || { echo "logrotate config check failed"; exit 1; }
update-rc.d hurd-relay-firstboot defaults
update-rc.d hurd-relay-rootdisk defaults
update-rc.d hurd-relay-nic defaults
# virtio-net (experimental): the virtio hurd packages from ~vioif1 on link
# NetBSD's vioif driver into rumpnet; hurd-relay-nic then points /dev/eth0 at
# it at boot when the VPS has a virtio-net NIC.
if grep -q librumpdev_virtio_if_vioif /hurd/rumpnet 2>/dev/null; then
	RUMPNET="e1000 (wm), virtio-net (vioif, experimental)"
else
	RUMPNET="no virtio-net"
fi
echo "  rumpnet: $RUMPNET"

step "root disk: wd0 (SATA/IDE), sd0 (virtio-scsi) or ld0 (virtio-blk), chosen at boot"
# What this image's rumpdisk can drive: the virtio hurd packages are
# versioned ~virtioN; ~virtio7 and later also drive virtio-blk (ld).
HURD_VER=$(dpkg-query -W -f '${Version}' hurd)
VIRTIO_REV=$(echo "$HURD_VER" | sed -n 's/.*~virtio\([0-9][0-9]*\).*/\1/p')
if [ -z "$VIRTIO_REV" ]; then RUMPDISK="SATA/IDE on PCI bus 0"
elif [ "$VIRTIO_REV" -ge 7 ]; then RUMPDISK="virtio-scsi, virtio-blk, PCI bridges"
else RUMPDISK="virtio-scsi, PCI bridges"; fi
echo "  hurd $HURD_VER: $RUMPDISK"
# 10_hurd writes the probed root device into grub.cfg; make it use the
# hurd_disk GRUB variable that 01_hurd_relay sets instead. 10_hurd is a
# conffile, and upgrades keep it (--force-confold).
if ! grep -q 'hurd_disk' /etc/grub.d/10_hurd; then
	cat > /tmp/10_hurd.awk <<'AWK'
{ print }
index($0, "device=$(echo \"$device\" | sed") && !done {
	print "  device=$(echo \"$device\" | sed -e 's/device:[a-z][a-z]*[0-9][0-9]*$/device:${hurd_disk}/')  # hurd-relay: chosen at boot"
	done = 1
}
AWK
	awk -f /tmp/10_hurd.awk /etc/grub.d/10_hurd > /tmp/10_hurd.new && cat /tmp/10_hurd.new > /etc/grub.d/10_hurd
	rm -f /tmp/10_hurd.awk /tmp/10_hurd.new
fi
grep -q 'device:${hurd_disk}' /etc/grub.d/10_hurd || { echo "could not patch 10_hurd"; exit 1; }
# (Re)create the sd0 nodes: Debian's image has old-style ones that point at
# gnumach's own driver. the virtio MAKEDEV routes sd* through rumpdisk.
(cd /dev && /sbin/MAKEDEV sd0 $(ls -d sd0s* 2>/dev/null)) || { echo "MAKEDEV sd0 failed"; exit 1; }
case "$RUMPDISK" in *virtio-blk*)
	(cd /dev && /sbin/MAKEDEV ld0 ld0s1 ld0s2) || { echo "MAKEDEV ld0 failed"; exit 1; } ;;
esac
update-grub >/dev/null 2>&1 || { echo "update-grub failed"; exit 1; }
grep -q 'root=part:2:device:${hurd_disk}' /boot/grub/grub.cfg || { echo "grub.cfg doesn't use hurd_disk"; exit 1; }
grep -q 'hurd-relay: root disk name' /boot/grub/grub.cfg || { echo "grub.cfg lacks 01_hurd_relay"; exit 1; }
ls /etc/rcS.d | grep -q 'hurd-relay-rootdisk' || { echo "hurd-relay-rootdisk not enabled"; exit 1; }
echo "  rcS: $(ls /etc/rcS.d | grep -E 'rootdisk|checkroot' | tr '\n' ' ')"
echo "  /dev/wd0s2: $(showtrans /dev/wd0s2)"
echo "  /dev/sd0s2: $(showtrans /dev/sd0s2)"
[ ! -e /dev/ld0s2 ] || echo "  /dev/ld0s2: $(showtrans /dev/ld0s2)"
# the virtio packages replace Debian's hurd and rump libraries under the
# same names. Hold them so the weekly upgrade can't swap Debian's back in
# (which would lose virtio/bridge support and leave the disk unbootable);
# hurd-relay-upgrade logs when Debian has a newer version of a held package.
if [ -n "$VIRTIO_REV" ]; then
	HOLD=$(dpkg-query -W -f '${Package} ${Version}\n' | awk '$2 ~ /~virtio/ {print $1}')
	[ -n "$HOLD" ] || { echo "no ~virtio packages found to hold"; exit 1; }
	apt-mark hold $HOLD >/dev/null || { echo "apt-mark hold failed"; exit 1; }
	echo "  held: $(apt-mark showhold | tr '\n' ' ')"
fi
# Our own tor build (+hurdrelayN) carries tor-patches/ (e.g. the accept()
# ENOTCONN fix), which Debian's next upload won't have. Hold it too, so the
# weekly upgrade only logs Debian's newer version instead of installing it.
TORHOLD=$(dpkg-query -W -f '${Package} ${Version}\n' tor tor-geoipdb 2>/dev/null | awk '$2 ~ /hurdrelay/ {print $1}')
if [ -n "$TORHOLD" ]; then
	apt-mark hold $TORHOLD >/dev/null || { echo "apt-mark hold tor failed"; exit 1; }
	echo "  held: $(apt-mark showhold | tr '\n' ' ')"
fi
sshd -t -f /etc/ssh/sshd_config 2>/dev/null || { echo "sshd config check failed"; exit 1; }

step "accounts: delete demo, lock root"
# (userdel, not deluser: full perl, which deluser --remove-home needs, is gone)
id demo >/dev/null 2>&1 && { userdel -r demo 2>/dev/null || true; }
! id demo >/dev/null 2>&1 || { echo "could not delete demo"; exit 1; }
rm -rf /home/demo
passwd -l root >/dev/null

step "network back to DHCP default, generic hostname"
cat > /etc/network/interfaces <<'EOF'
source /etc/network/interfaces.d/*
auto lo
iface lo inet loopback

auto /dev/eth0
iface /dev/eth0 inet dhcp
EOF
echo hurd-relay > /etc/hostname
sed -i 's/\bdebian\b/hurd-relay/g' /etc/hosts

step "image release info"
cat > /etc/hurd-relay-release <<EOF
hurd-relay image
built: $(date -u '+%F')
base: ${BASE_IMAGE:-unknown}
tor: $(dpkg-query -W -f '${Version}' tor)
hurd: $(dpkg-query -W -f '${Version}' hurd)
rumpdisk: $RUMPDISK
rumpnet: $RUMPNET
EOF

step "scrub per-machine state"
apt-get clean
rm -rf /var/lib/apt/lists/*
rm -rf /var/lib/tor/* /etc/tor/torrc.dpkg-* 2>/dev/null || true
rm -f /etc/ssh/ssh_host_*
rm -f /var/lib/random-seed
: > /etc/machine-id
rm -f /var/lib/dbus/machine-id
rm -f /var/lib/hurd-relay/* 2>/dev/null || true
find /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' -o -name '*.old' \) -delete
find /var/log -type f -exec sh -c ': > "$1"' _ {} \;
rm -f /root/.bash_history /home/*/.bash_history
rm -rf /tmp/* /var/tmp/*
# the build's SSH key goes last, then power off (the key is gone, so the
# build host can't log in again to do it)
rm -rf /root/.ssh
step "done; halting"
setsid sh -c 'sleep 3; halt' </dev/null >/dev/null 2>&1 &
