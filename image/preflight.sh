#!/bin/sh
# preflight.sh — check a VPS (booted into its Linux rescue system) before
# installing hurd-relay, and write the network settings into your config.
#
#   ./preflight.sh root@RESCUE-IP [DISK] [--config FILE]     (DISK default /dev/sda)
#
# Checks: BIOS (not UEFI), target disk on SATA/AHCI or IDE (virtio-scsi,
# virtio-blk or a disk behind a PCI bridge only with the virtio packages),
# e1000 NIC (virtio-net is experimental), disk >= 4 GB, RAM, and the tools install-image.sh
# needs on the rescue side. Exits 1 if any check FAILs. Changes nothing on the VPS.
#
# --config FILE: if FILE doesn't exist, create it from hurd-relay.conf.example
# with the network settings filled in (plus ADMIN_USER/ADMIN_SSH_KEY from your
# login and ~/.ssh/id_ed25519.pub, if present). If it exists, only its
# NET/ADDRESS/GATEWAY/DNS lines are replaced. Then edit the rest by hand and
# run install-image.sh with it.
# (TARGET "--local" runs the checks on this machine, for testing.)
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
[ $# -ge 1 ] || { sed -n '2,17p' "$0"; exit 2; }
TARGET=$1; shift
DISK=/dev/sda CONFIG=
while [ $# -gt 0 ]; do
	case "$1" in
		--config) CONFIG=${2:?--config needs a file}; shift 2 ;;
		*) DISK=$1; shift ;;
	esac
done

if [ "$TARGET" = --local ]; then
	out=$(sh "$HERE/preflight-remote.sh" "$DISK")
else
	out=$(ssh -o ConnectTimeout=15 "$TARGET" sh -s "$DISK" < "$HERE/preflight-remote.sh") \
		|| { echo "preflight: could not run checks on $TARGET"; exit 1; }
fi

echo "preflight: $TARGET, disk $DISK"
echo "$out" | sed -n 's/^CHECK \([A-Z]*\) \(.*\)/  \1\t\2/p' | sed 's/^  OK\t/  ok    /; s/^  WARN\t/  WARN  /; s/^  FAIL\t/  FAIL  /; s/^  NEED\t/  needs /'
ROOTDISK=$(echo "$out" | sed -n 's/^ROOTDISK //p' | head -1)
[ -z "$ROOTDISK" ] || echo "  root disk under Hurd: $ROOTDISK"
NIC=$(echo "$out" | sed -n 's/^NIC //p' | head -1)
[ -z "$NIC" ] || echo "  network under Hurd: $NIC via rumpnet (experimental)"
if echo "$out" | grep -q '^CHECK NEED'; then
	echo "  'needs': only images built with the virtio packages support this"
	echo "  (rumpdisk/rumpnet lines in the image's /etc/hurd-relay-release; install-image.sh checks them)."
fi
NETLINES=$(echo "$out" | sed -n 's/^CONF //p')

if [ -n "$CONFIG" ]; then
	echo
	if [ -z "$NETLINES" ]; then
		echo "preflight: no network settings detected; fill NET/ADDRESS/GATEWAY/DNS in $CONFIG by hand"
	fi
	umask 077
	if [ ! -e "$CONFIG" ]; then
		EXAMPLE=$HERE/hurd-relay.conf.example
		[ -f "$EXAMPLE" ] || EXAMPLE=$HERE/overlay/hurd-relay.conf.example
		[ -f "$EXAMPLE" ] || { echo "preflight: hurd-relay.conf.example not found next to this script"; exit 1; }
		cp "$EXAMPLE" "$CONFIG"
		user=$(id -un)
		if echo "$user" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$' && [ "$user" != root ]; then
			sed -i "s/^ADMIN_USER=.*/ADMIN_USER=$user/" "$CONFIG"
		fi
		for k in "$HOME/.ssh/id_ed25519.pub" "$HOME/.ssh/id_ecdsa.pub" "$HOME/.ssh/id_rsa.pub"; do
			if [ -r "$k" ]; then
				key=$(head -1 "$k" | sed 's/[\/&|]/\\&/g')
				sed -i "s|^ADMIN_SSH_KEY=.*|ADMIN_SSH_KEY=\"$key\"|" "$CONFIG"
				break
			fi
		done
		created=1
	else
		created=0
	fi
	if [ -n "$NETLINES" ]; then
		# replace every NET/ADDRESS/GATEWAY/DNS line (set or commented out) with the
		# detected block, at the position of the first one
		tmp=$(mktemp "$CONFIG.XXXXXX")
		printf '%s\n' "$NETLINES" > "$tmp.net"
		awk -v netfile="$tmp.net" '
			/^#?[[:space:]]*(NET|ADDRESS|GATEWAY|DNS)=/ || /^# the provider runs DHCP/ {
				if (!done) { print "# network: detected by preflight.sh from the rescue system"
				             while ((getline l < netfile) > 0) print l; done = 1 }
				next }
			/^# network: detected by preflight.sh/ { next }
			{ print }
			END { if (!done) { print ""; print "# network: detected by preflight.sh from the rescue system"
			                   while ((getline l < netfile) > 0) print l } }' "$CONFIG" > "$tmp"
		mv "$tmp" "$CONFIG"; rm -f "$tmp.net"
	fi
	chmod 600 "$CONFIG"
	if [ "$created" = 1 ]; then
		echo "preflight: created $CONFIG (mode 600) with the network settings filled in."
	else
		echo "preflight: updated the network settings in $CONFIG."
	fi
	echo "  Still to check or fill in: HOSTNAME, ADMIN_USER, ADMIN_SSH_KEY, TOR_NICKNAME,"
	echo "  TOR_CONTACT, bandwidth and family settings. Then:"
	echo "  ./install-image.sh <image>.img.xz $CONFIG $TARGET $DISK"
elif [ -n "$NETLINES" ]; then
	echo
	echo "Network lines for your hurd-relay.conf (or rerun with --config FILE to write them):"
	printf '%s\n' "$NETLINES" | sed 's/^/    /'
fi

if echo "$out" | grep -q '^CHECK FAIL'; then
	echo; echo "preflight: FAILED; Hurd is unlikely to boot or install on this VPS as configured."
	exit 1
fi
echo; echo "preflight: OK"
