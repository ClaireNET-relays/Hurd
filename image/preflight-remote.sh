#!/bin/sh
# preflight-remote.sh — runs ON the VPS's Linux rescue system (piped over SSH by
# preflight.sh). Checks the virtual hardware against what GNU/Hurd supports and
# reports the network settings. Reads /sys and /proc; needs no lspci.
# Output lines: "CHECK <OK|WARN|FAIL> <what>: <detail>" and "CONF <KEY>=<value>".
DISK=${1:-sda}
DISK=${DISK#/dev/}
say() { echo "CHECK $1 $2"; }

pci_of() {	# the nearest PCI device a /sys path hangs off (not a bridge above it)
	p=$(readlink -f "$1"); d=
	while [ "$p" != / ] && [ -n "$p" ]; do
		[ -n "$d" ] || case "$(basename "$p")" in [0-9a-f][0-9a-f][0-9a-f][0-9a-f]:*:*.*) d=$p ;; esac
		p=$(dirname "$p")
	done
	echo "$d"
}
pci_bus() { basename "$1" | awk -F: 'NF == 3 {print $2}'; }	# 0000:04:00.0 -> 04
ids() { echo "$(cat "$1/vendor" 2>/dev/null | sed 's/0x//'):$(cat "$1/device" 2>/dev/null | sed 's/0x//')"; }

# ---- firmware -------------------------------------------------------------------
if [ -d /sys/firmware/efi ]; then
	say FAIL "firmware: rescue booted via UEFI; the image boots with legacy BIOS only (ask for BIOS/SeaBIOS)"
else
	say OK "firmware: legacy BIOS"
fi

# ---- target disk -------------------------------------------------------------------
if [ ! -e "/sys/block/$DISK" ]; then
	say FAIL "disk: /dev/$DISK not found (disks: $(ls /sys/block | grep -vE '^(loop|ram|sr|zram)' | tr '\n' ' '))"
else
	size=$(( $(cat "/sys/block/$DISK/size") * 512 / 1000000000 ))
	if [ "$size" -ge 4 ]; then say OK "disk size: /dev/$DISK ${size} GB"; else say FAIL "disk size: /dev/$DISK ${size} GB (need 4 GB+)"; fi
	pci=$(pci_of "/sys/block/$DISK/device")
	cls=$(cat "$pci/class" 2>/dev/null); id=$(ids "$pci"); drv=$(basename "$(readlink "$pci/driver" 2>/dev/null)" 2>/dev/null)
	# "NEED" = works only with an image built with the virtio hurd and
	# rumpkernel packages (install-image.sh checks the image).
	case "$id:$cls" in
		1af4:1048:*|1af4:1004:*)
			say NEED "disk controller: virtio-scsi ($id, driver $drv); the root disk will be sd0"
			echo "ROOTDISK sd0" ;;
		1af4:1042:*|1af4:1001:*)
			say NEED "disk controller: virtio-blk ($id, driver $drv); the root disk will be ld0"
			echo "ROOTDISK ld0" ;;
		1af4:*) say FAIL "disk controller: virtio ($id, driver $drv); not virtio-scsi or virtio-blk, which Hurd can't boot from; ask for virtio-scsi, SATA/AHCI or IDE" ;;
		*:0x0106*) say OK "disk controller: SATA/AHCI ($id, driver $drv)"; echo "ROOTDISK wd0" ;;
		*:0x0101*) say OK "disk controller: IDE ($id, driver $drv)"; echo "ROOTDISK wd0" ;;
		*) say WARN "disk controller: class $cls ($id, driver ${drv:-?}); untested with Hurd" ;;
	esac
	# Stock Hurd's rumpdisk only scans PCI bus 0: a controller behind a bridge
	# (e.g. a q35 root port) is invisible to it. the virtio build adds bridges.
	bus=$(pci_bus "$pci")
	if [ -n "$bus" ] && [ "$bus" != 00 ]; then
		say NEED "disk controller location: PCI bus $bus, behind a bridge ($(basename "$pci")); stock Hurd only finds disks on bus 0"
	fi
	mounted=$(grep "^/dev/$DISK" /proc/mounts | awk '{print $1" on "$2}' | tr '\n' ' ')
	[ -z "$mounted" ] || say FAIL "disk in use: $mounted (unmount first)"
fi

# ---- network card(s) ---------------------------------------------------------------
found=0
for d in /sys/bus/pci/devices/*; do
	case "$(cat "$d/class")" in 0x0200*) ;; *) continue ;; esac
	found=1; id=$(ids "$d"); drv=$(basename "$(readlink "$d/driver" 2>/dev/null)" 2>/dev/null)
	case "$id" in
		8086:100e) say OK "NIC: Intel 82540EM e1000 ($id, driver $drv)" ;;
		1af4:1000|1af4:1041)
			say NEED "NIC: virtio-net ($id, driver $drv); EXPERIMENTAL, smoke-tested only: rumpnet's vioif0 becomes /dev/eth0 (e1000 is the tested NIC)"
			echo "NIC vioif0" ;;
		1af4:*) say FAIL "NIC: virtio ($id, driver $drv); not a virtio-net device Hurd knows, ask for e1000" ;;
		8086:*) say WARN "NIC: Intel $id (driver ${drv:-?}); not the tested 82540EM, may or may not work" ;;
		*) say WARN "NIC: $id (driver ${drv:-?}); untested with Hurd" ;;
	esac
	bus=$(pci_bus "$d")
	[ "$bus" = 00 ] || say WARN "NIC location: PCI bus $bus, behind a bridge ($(basename "$d")); untested with Hurd's network driver (bus 0 is tested)"
done
[ $found = 1 ] || say FAIL "NIC: no PCI network card found"

# ---- RAM / CPU -------------------------------------------------------------------
mem=$(awk '/^MemTotal:/ {print int($2/1024)}' /proc/meminfo)
if [ "$mem" -ge 900 ]; then say OK "RAM: ${mem} MB"; else say WARN "RAM: ${mem} MB (1 GB recommended)"; fi
say OK "CPUs: $(grep -c ^processor /proc/cpuinfo) (Hurd will use 1)"

# ---- tools needed by install-image.sh ------------------------------------------------
missing=
for t in xz dd e2fsck resize2fs; do command -v $t >/dev/null || missing="$missing $t"; done
command -v sfdisk >/dev/null || command -v parted >/dev/null || missing="$missing sfdisk/parted"
if [ -z "$missing" ]; then say OK "rescue tools: present"; else say FAIL "rescue tools missing:$missing"; fi

# ---- network settings ------------------------------------------------------------------
gw=$(ip -4 route show default 2>/dev/null | awk '{print $3; exit}')
dev=$(ip -4 route show default 2>/dev/null | awk '{for(i=1;i<NF;i++) if($i=="dev") {print $(i+1); exit}}')
if [ -z "$gw" ] && [ -r /proc/net/route ]; then	# no iproute2
	set -- $(awk '$2=="00000000" {print $1, $3; exit}' /proc/net/route)
	dev=${1:-}; h=${2:-}
	[ -n "$h" ] && gw=$(printf '%d.%d.%d.%d' 0x${h#??????} 0x$(echo $h | cut -c5-6) 0x$(echo $h | cut -c3-4) 0x$(echo $h | cut -c1-2))
fi
addr=$(ip -4 -o addr show dev "$dev" scope global 2>/dev/null | awk '{print $4; exit}')
rc=/etc/resolv.conf; [ -r /run/systemd/resolve/resolv.conf ] && rc=/run/systemd/resolve/resolv.conf
dns=$(awk '/^nameserver/ && $2 !~ /^127\./ && $2 !~ /:/ {printf "%s ", $2}' "$rc" 2>/dev/null | sed 's/ $//')
dhcp=no
if ls /var/lib/dhcp/*.lease* /var/lib/dhclient/*.lease* /run/systemd/netif/leases/* /var/lib/dhcpcd/*.lease /var/lib/NetworkManager/*.lease 2>/dev/null | grep -q . \
	|| pgrep -x 'dhclient|dhcpcd|udhcpc' >/dev/null 2>&1; then dhcp=yes; fi
if [ -n "$addr" ] && [ -n "$gw" ]; then
	say OK "network: $addr via $gw on $dev; DNS ${dns:-none found}; rescue used DHCP: $dhcp"
	echo "CONF NET=static"
	echo "CONF ADDRESS=$addr"
	echo "CONF GATEWAY=$gw"
	echo "CONF DNS=\"${dns:-9.9.9.9 1.1.1.1}\""
	[ "$dhcp" = yes ] && echo "CONF # the provider runs DHCP, so NET=dhcp would also work"
else
	say WARN "network: couldn't read IPv4 address/gateway; fill NET/ADDRESS/GATEWAY/DNS by hand"
fi
ip -6 -o addr show scope global 2>/dev/null | grep -q . && say OK "IPv6: present (the relay is IPv4-only; fine)"
exit 0
