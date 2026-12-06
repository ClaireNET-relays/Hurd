#!/bin/sh
# install-image.sh — put your hurd-relay.conf into the image, then install it.
#
#   ./install-image.sh [--tor-data DIR] IMAGE.img.xz CONFIG root@RESCUE-IP [DISK]
#       Write the configured image to DISK (default /dev/sda) on a VPS booted
#       into a Linux rescue system, then grow the root partition to fill it.
#   ./install-image.sh [--tor-data DIR] IMAGE.img.xz CONFIG --output FILE.img
#       Just produce the configured raw image.
#
# --tor-data DIR: move an existing relay here, keeping its identity. DIR is a
# copy of the old relay's Tor DataDirectory (keys/ and optionally state). The
# relay keys and state are put in /hurd-relay-tor in the image; first boot
# moves them into /var/lib/tor with the right owner. Stop the old relay first:
# two relays must never run with the same keys.
#
# The config is written to /hurd-relay.conf on partition 2 (mode 600), where
# the image's first boot finds it, applies it and shreds it. Runs as a normal
# user (debugfs, no mounting). The local temporary image holds your config,
# including any family key, and is shredded afterwards.
# Runs preflight.sh against the rescue system first and stops if it fails
# (FORCE=1 overrides). Set YES=1 to skip the confirmation prompt.
# Root disk: wd0 (SATA/IDE), sd0 (virtio-scsi) or ld0 (virtio-blk), from
# preflight; with --output, ROOT_DISK=sd0|ld0 sets it (default wd0). The image
# falls back to wd0 if that controller is gone: see /etc/grub.d/01_hurd_relay.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
WORK=$HERE/work
msg() { echo "install-image: $*"; }
die() { msg "ERROR: $*"; exit 1; }

TOR_DATA=
while [ $# -gt 0 ]; do
	case "$1" in
		--tor-data) TOR_DATA=${2:?--tor-data needs a directory}; shift 2 ;;
		*) break ;;
	esac
done
[ $# -ge 3 ] || { sed -n '2,24p' "$0"; exit 2; }
XZ=$1 CONF=$2 TARGET=$3 DISK=${4:-/dev/sda}
[ -f "$XZ" ] || die "no such image: $XZ"
[ -f "$CONF" ] || die "no such config: $CONF"
case "$CONF" in */*) ;; *) CONF=./$CONF ;; esac	# '.' searches PATH for bare names
if [ "$TARGET" = --output ]; then
	OUTPUT=${4:?--output needs a file name}
	[ ! -e "$OUTPUT" ] || die "$OUTPUT already exists"
fi

# ---- check the config (the same rules first boot applies) ---------------------
sh -n "$CONF" || die "$CONF is not valid sh syntax"
( set +u; . "$CONF"
  echo "$ADMIN_USER" | grep -Eq '^[a-z_][a-z0-9_-]{0,31}$' && [ "$ADMIN_USER" != root ] || { echo "ADMIN_USER missing or invalid"; exit 1; }
  echo "$ADMIN_SSH_KEY" | grep -Eq '^(ssh-|ecdsa-|sk-)' || { echo "ADMIN_SSH_KEY missing or not an OpenSSH public key"; exit 1; }
  echo "$TOR_NICKNAME" | grep -Eq '^[A-Za-z0-9]{1,19}$' || { echo "TOR_NICKNAME must be 1-19 letters/digits"; exit 1; }
  [ -n "$TOR_CONTACT" ] || { echo "TOR_CONTACT is required"; exit 1; }
  case "${NET:-dhcp}" in
	dhcp) ;;
	static) [ -n "${ADDRESS:-}" ] && [ -n "${GATEWAY:-}" ] && [ -n "${DNS:-}" ] || { echo "NET=static needs ADDRESS, GATEWAY and DNS"; exit 1; } ;;
	*) echo "NET must be dhcp or static"; exit 1 ;;
  esac
  case "${AUTO_UPGRADE:-weekly}" in weekly|off) ;; *) echo "AUTO_UPGRADE must be weekly or off"; exit 1 ;; esac
  if [ -n "${TOR_FAMILY_ID:-}" ] && [ -z "${TOR_FAMILY_KEY_B64:-}" ]; then echo "TOR_FAMILY_ID needs TOR_FAMILY_KEY_B64"; exit 1; fi
  if [ -n "${TOR_FAMILY_KEY_B64:-}" ]; then printf '%s' "$TOR_FAMILY_KEY_B64" | base64 -d >/dev/null 2>&1 || { echo "TOR_FAMILY_KEY_B64 is not valid base64"; exit 1; }; fi
) || die "config check failed: $CONF"
msg "config OK"

# ---- check the old relay's Tor data (--tor-data) ------------------------------
# The files that make up a relay's identity and onion keys. Family keys come
# from the config (TOR_FAMILY_KEY_B64); caches are re-downloaded.
TOR_KEY_FILES="secret_id_key ed25519_master_id_secret_key ed25519_master_id_secret_key_encrypted \
	ed25519_master_id_public_key ed25519_signing_secret_key ed25519_signing_cert \
	secret_onion_key secret_onion_key.old secret_onion_key_ntor secret_onion_key_ntor.old"
if [ -n "$TOR_DATA" ]; then
	case "$TOR_DATA" in *[[:space:]]*) die "--tor-data: the path must not contain spaces (debugfs can't write it)" ;; esac
	K=$TOR_DATA/keys
	[ -r "$K/secret_id_key" ] || die "--tor-data: no readable $K/secret_id_key (give the old DataDirectory, which holds keys/)"
	if [ -e "$K/ed25519_master_id_secret_key" ] || [ -e "$K/ed25519_master_id_secret_key_encrypted" ]; then :
	elif [ -e "$K/ed25519_signing_secret_key" ] && [ -e "$K/ed25519_signing_cert" ]; then
		msg "--tor-data: offline master key (signing key + cert only); renew the cert before it expires, as before"
	else
		msg "WARNING: --tor-data: no ed25519 keys in $K. Tor will make a new ed25519 identity, and the"
		msg "  directory authorities may reject the relay: they pin its RSA key to the old ed25519 key."
	fi
	if command -v openssl >/dev/null; then
		fp=$(openssl rsa -in "$K/secret_id_key" -RSAPublicKey_out -outform DER 2>/dev/null | sha1sum | cut -c1-40 | tr a-f A-F)
		[ "$fp" != DA39A3EE5E6B4B0D3255BFEF95601890AFD80709 ] || die "--tor-data: $K/secret_id_key is not an RSA key"
		msg "restoring relay identity $fp"
	fi
	[ ! -e "$TOR_DATA/state" ] || [ -r "$TOR_DATA/state" ] || die "--tor-data: $TOR_DATA/state is not readable"
	# The family key isn't copied from here: it comes from the config. If the
	# old relay had one, the config must carry the same key, or the relay
	# would silently leave its family.
	cfam=$( (set +u; . "$CONF"; printf '%s' "${TOR_FAMILY_KEY_B64:-}") | base64 -d 2>/dev/null | sha256sum | cut -c1-64)
	nofam=$(printf '' | sha256sum | cut -c1-64)
	for fk in "$K"/*.secret_family_key; do
		[ -f "$fk" ] || continue
		if [ "$cfam" = "$nofam" ]; then
			msg "ERROR: the old relay has a family key ($(basename "$fk")), but $CONF has no TOR_FAMILY_KEY_B64."
			msg "  The family key comes from the config. Add to it:"
			msg "    TOR_FAMILY_KEY_B64=\"<the output of: base64 -w0 $fk>\""
			msg "    TOR_FAMILY_ID=\"<the FamilyId from the old relay's torrc>\""
			die "family key not in the config"
		fi
		[ "$(sha256sum < "$fk" | cut -c1-64)" = "$cfam" ] && famok=1
	done
	if [ "${famok:-0}" = 0 ] && [ "$cfam" != "$nofam" ] && ls "$K"/*.secret_family_key >/dev/null 2>&1; then
		die "TOR_FAMILY_KEY_B64 in $CONF is not the old relay's family key ($(cd "$K" && ls *.secret_family_key | tr '\n' ' ' | sed 's/ $//'))"
	fi
	[ "${famok:-0}" = 0 ] || msg "family key in the config matches the old relay's"
	msg "make sure the old relay is stopped before this one boots"
fi

if [ -f "$XZ.sha512" ]; then
	(cd "$(dirname "$XZ")" && sha512sum -c --quiet "$(basename "$XZ").sha512") || die "image does not match $XZ.sha512"
	msg "image checksum OK"
else
	msg "warning: no $XZ.sha512 next to the image; not verified"
fi

# ---- check the VPS before doing any work ----------------------------------------
NEEDS_VIRTIO=0 NEEDS_VIOIF=0
if [ "$TARGET" != --output ]; then
	pfrc=0; pf=$("$HERE/preflight.sh" "$TARGET" "$DISK") || pfrc=$?
	printf '%s\n' "$pf"
	[ $pfrc = 0 ] || [ "${FORCE:-0}" = 1 ] || die "preflight failed (FORCE=1 to install anyway)"
	printf '%s\n' "$pf" | grep '^  needs ' | grep -q 'disk' && NEEDS_VIRTIO=1
	printf '%s\n' "$pf" | grep -q '^  network under Hurd: vioif0' && NEEDS_VIOIF=1
	[ -n "${ROOT_DISK:-}" ] || ROOT_DISK=$(printf '%s\n' "$pf" | sed -n 's/^  root disk under Hurd: //p')
fi
ROOT_DISK=${ROOT_DISK:-wd0}
case "$ROOT_DISK" in wd0|sd0|ld0) ;; *) die "ROOT_DISK must be wd0 (SATA/IDE), sd0 (virtio-scsi) or ld0 (virtio-blk)" ;; esac
[ "$ROOT_DISK" = wd0 ] || NEEDS_VIRTIO=1

# ---- inject the config ----------------------------------------------------------
mkdir -p "$WORK"
IMG=$WORK/configured.$$.img
cleanup() { if [ -e "$IMG" ]; then shred -n1 -u "$IMG" 2>/dev/null || rm -f "$IMG"; fi; }
trap cleanup EXIT INT TERM
umask 077
xz -dc "$XZ" > "$IMG"
START=$(/sbin/sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
[ -n "$START" ] || die "no Linux partition in image"
FS="$IMG?offset=$((START * 512))"
/sbin/debugfs -w "$FS" >/dev/null 2>&1 <<EOF
rm /hurd-relay.conf
write $CONF /hurd-relay.conf
sif /hurd-relay.conf mode 0100600
sif /hurd-relay.conf uid 0
sif /hurd-relay.conf gid 0
EOF
/sbin/debugfs -R "stat /hurd-relay.conf" "$FS" 2>/dev/null | grep -q 'Mode:  0600' || die "could not write config into image"
[ "$(/sbin/debugfs -R "cat /hurd-relay.conf" "$FS" 2>/dev/null | sha256sum)" = "$(sha256sum < "$CONF")" ] \
	|| die "config in image differs from $CONF"
msg "config written to /hurd-relay.conf in the image"

# ---- root disk name: wd0 (SATA/IDE), sd0 (virtio-scsi) or ld0 (virtio-blk) ----------
rumpdisk=$(/sbin/debugfs -R "cat /etc/hurd-relay-release" "$FS" 2>/dev/null | sed -n 's/^rumpdisk: //p')
if [ "$NEEDS_VIRTIO" = 1 ]; then
	case "$ROOT_DISK" in sd0) need=virtio-scsi ;; ld0) need=virtio-blk ;; *) need="PCI bridges" ;; esac
	case "$rumpdisk" in
		*"$need"*) ;;
		*) die "this VPS needs $need support in rumpdisk, which this image lacks (rumpdisk: ${rumpdisk:-unknown}); use an image built with the virtio packages" ;;
	esac
fi
# virtio-net (experimental): the image's rumpnet must have the vioif driver;
# hurd-relay-nic then points /dev/eth0 at it at boot.
if [ "$NEEDS_VIOIF" = 1 ]; then
	rumpnet=$(/sbin/debugfs -R "cat /etc/hurd-relay-release" "$FS" 2>/dev/null | sed -n 's/^rumpnet: //p')
	case "$rumpnet" in
		*vioif*) msg "virtio-net NIC: EXPERIMENTAL, smoke-tested only; keep the web console handy in case the network doesn't come up" ;;
		*) die "this VPS has a virtio-net NIC, and this image's rumpnet has no virtio-net driver (rumpnet: ${rumpnet:-unknown}); use an image built with the vioif packages, or switch the VPS to e1000" ;;
	esac
fi
grub_set() {	# key value: set a variable in the image's GRUB environment block
	ge=$WORK/grubenv.$$
	{ echo "# GRUB Environment Block"
	  echo "# WARNING: Do not edit this file by tools other than grub-editenv!!!"
	  /sbin/debugfs -R "cat /boot/grub/grubenv" "$FS" 2>/dev/null | grep -v '^#' | grep -v "^$1=" | grep . || true
	  echo "$1=$2"; } > "$ge"
	pad=$((1024 - $(wc -c < "$ge")))
	[ $pad -ge 0 ] || die "GRUB environment block too large"
	head -c $pad /dev/zero | tr '\0' '#' >> "$ge"
	printf 'rm /boot/grub/grubenv\nwrite %s /boot/grub/grubenv\nsif /boot/grub/grubenv mode 0100644\nsif /boot/grub/grubenv uid 0\nsif /boot/grub/grubenv gid 0\n' "$ge" \
		| /sbin/debugfs -w -f - "$FS" >/dev/null 2>&1
	rm -f "$ge"
	/sbin/debugfs -R "cat /boot/grub/grubenv" "$FS" 2>/dev/null | grep -qx "$1=$2" || die "could not set $1 in the image's grubenv"
}
grub_set hurd_disk "$ROOT_DISK"
if [ "$ROOT_DISK" != wd0 ]; then
	/sbin/debugfs -R "cat /etc/fstab" "$FS" 2>/dev/null | sed "s#^/dev/wd0s\([0-9]\)#/dev/${ROOT_DISK}s\1#" > "$WORK/fstab.$$"
	printf 'rm /etc/fstab\nwrite %s /etc/fstab\nsif /etc/fstab mode 0100644\nsif /etc/fstab uid 0\nsif /etc/fstab gid 0\n' "$WORK/fstab.$$" \
		| /sbin/debugfs -w -f - "$FS" >/dev/null 2>&1
	rm -f "$WORK/fstab.$$"
	/sbin/debugfs -R "cat /etc/fstab" "$FS" 2>/dev/null | grep -q "^/dev/${ROOT_DISK}s2[[:space:]]*/[[:space:]]" \
		|| die "could not set the root disk in the image's fstab"
fi
msg "root disk: $ROOT_DISK (rumpdisk: ${rumpdisk:-unknown}); GRUB falls back to wd0 if that controller is gone"

if [ -n "$TOR_DATA" ]; then
	R=/hurd-relay-tor
	{ echo "mkdir $R"; echo "mkdir $R/keys"
	  echo "sif $R mode 040700"; echo "sif $R/keys mode 040700"
	  for f in $TOR_KEY_FILES; do
		[ -f "$TOR_DATA/keys/$f" ] || continue
		echo "write $TOR_DATA/keys/$f $R/keys/$f"; echo "sif $R/keys/$f mode 0100600"
	  done
	  [ -f "$TOR_DATA/state" ] && { echo "write $TOR_DATA/state $R/state"; echo "sif $R/state mode 0100600"; }
	} > "$WORK/tor-restore.$$.cmd"
	# owner root for everything written
	for p in $R $R/keys $(sed -n "s|^write [^ ]* ||p" "$WORK/tor-restore.$$.cmd"); do
		echo "sif $p uid 0"; echo "sif $p gid 0"
	done >> "$WORK/tor-restore.$$.cmd"
	/sbin/debugfs -w -f "$WORK/tor-restore.$$.cmd" "$FS" >/dev/null 2>&1
	rm -f "$WORK/tor-restore.$$.cmd"
	n=0
	for f in $TOR_KEY_FILES; do
		[ -f "$TOR_DATA/keys/$f" ] || continue
		[ "$(/sbin/debugfs -R "cat $R/keys/$f" "$FS" 2>/dev/null | sha256sum)" = "$(sha256sum < "$TOR_DATA/keys/$f")" ] \
			|| die "could not write $f into the image"
		n=$((n + 1))
	done
	if [ -f "$TOR_DATA/state" ]; then
		[ "$(/sbin/debugfs -R "cat $R/state" "$FS" 2>/dev/null | sha256sum)" = "$(sha256sum < "$TOR_DATA/state")" ] \
			|| die "could not write state into the image"
		st=", state"
	fi
	msg "tor data written to $R in the image ($n key files${st:-})"
fi

if [ "$TARGET" = --output ]; then
	mv "$IMG" "$OUTPUT"
	msg "configured image: $OUTPUT (contains your config: keep it private, delete after use)"
	exit 0
fi

# ---- write to the VPS disk over SSH ----------------------------------------------
SSH="ssh -o ConnectTimeout=15 $TARGET"
case "$DISK" in *[0-9]) PART=${DISK}p2 ;; *) PART=${DISK}2 ;; esac
msg "target disk on $TARGET:"
$SSH "lsblk -o NAME,SIZE,TYPE,MODEL,MOUNTPOINTS $DISK" || die "cannot see $DISK on $TARGET"
if [ "${YES:-0}" != 1 ]; then
	printf 'install-image: ERASE %s on %s and install hurd-relay? Type yes: ' "$DISK" "$TARGET"
	read -r answer; [ "$answer" = yes ] || die "aborted"
fi
msg "writing image (fast xz over SSH)"
xz -T0 -1 -c "$IMG" | $SSH "xz -dc | dd of=$DISK bs=4M conv=fsync status=none" || die "write failed"
msg "growing partition 2 to fill $DISK"
$SSH sh -s <<EOF || die "growing the root partition failed (the image is written; grow it by hand)"
set -e
if command -v parted >/dev/null; then parted -s $DISK resizepart 2 100%
else echo ', +' | sfdisk -N 2 --no-reread $DISK >/dev/null; fi
blockdev --rereadpt $DISK 2>/dev/null || partx -u $DISK 2>/dev/null || true
sleep 1
e2fsck -fy $PART >/dev/null 2>&1 || [ \$? -le 1 ]
resize2fs $PART
sync
EOF
msg "done. Detach the rescue ISO and reboot the VPS; first boot applies the config."
