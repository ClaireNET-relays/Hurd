#!/bin/sh
# build-image.sh — build a shareable hurd-relay image from Debian's GNU/Hurd image.
#
#   ./build-image.sh            known-good base (pinned below), downloaded if missing
#   ./build-image.sh --latest   newest debian-hurd-amd64 image Debian has published
#   ./build-image.sh FILE       a debian-hurd-amd64-YYYYMMDD.img.tar.xz you already have
#
# Base images are cached in ../images/. The pinned base is checked against the
# SHA-512 below; any other base against Debian's SHA512SUMS (over HTTPS).
# After a --latest build passes test-image.sh, update PINNED_* to promote it.
#
# Needs: qemu-system-x86_64 with KVM, e2fsprogs (debugfs), curl, xz, ssh, nc.
# No root needed. Output: out/hurd-relay-amd64-<base date>-<build date>[-N].img.xz (+ .sha512);
# -N is added when a build from the same day already exists, so none is overwritten.
# DEBS=DIR also installs the .debs in DIR over Debian's (e.g. a newer tor from
# build-tor-deb.sh: DEBS=out/debs ./build-image.sh).
set -eu

PINNED_NAME=debian-hurd-amd64-20260314.img.tar.xz
PINNED_SHA512=0c6151e7a402c065ef337841a2586e5c6a9799955d4f25d454cb7c6e6d54e7e2d52768aea0874a794aa285089a085c3b99702de475bc2fc4f250a2ce5a9f6cf0

HERE=$(cd "$(dirname "$0")" && pwd)
IMAGES=${IMAGES:-$HERE/../images}
WORK=$HERE/work
OUT=$HERE/out
BASE_URL=https://cdimage.debian.org/cdimage/ports/latest/hurd-amd64
SSH_PORT=${SSH_PORT:-2223}
MON=$WORK/monitor.sock
mkdir -p "$IMAGES" "$WORK" "$OUT"

msg() { echo "build-image: $*"; }
die() { msg "ERROR: $*"; exit 1; }
fetch() {	# fetch NAME into $IMAGES unless already there
	[ -f "$IMAGES/$1" ] && return 0
	msg "downloading $1"
	curl -fSL -o "$IMAGES/$1.part" "$BASE_URL/$1" || die "download failed: $BASE_URL/$1
  (Debian rotates old images out of latest/; download it elsewhere and pass the file)"
	mv "$IMAGES/$1.part" "$IMAGES/$1"
}

# ---- 1. base image ----------------------------------------------------------
case "${1:-}" in
	"")       NAME=$PINNED_NAME; fetch "$NAME"; TARBALL=$IMAGES/$NAME ;;
	--latest) NAME=$(curl -fsSL "$BASE_URL/" | grep -o 'debian-hurd-amd64-[0-9]\{8\}\.img\.tar\.xz' | sort -u | tail -1)
	          [ -n "$NAME" ] || die "could not list images at $BASE_URL"
	          msg "latest published base: $NAME (pinned: $PINNED_NAME)"
	          fetch "$NAME"; TARBALL=$IMAGES/$NAME ;;
	-*)       sed -n '2,13p' "$0"; exit 2 ;;
	*)        TARBALL=$1; NAME=$(basename "$TARBALL"); [ -f "$TARBALL" ] || die "no such file: $TARBALL" ;;
esac
BASE_DATE=$(echo "$NAME" | grep -o '[0-9]\{8\}') || die "no date in $NAME"

if [ "$NAME" = "$PINNED_NAME" ]; then
	echo "$PINNED_SHA512  $TARBALL" | sha512sum -c --quiet || die "$NAME does not match the pinned SHA-512"
	msg "base $NAME verified (pinned hash)"
else
	curl -fsSL -o "$WORK/SHA512SUMS" "$BASE_URL/SHA512SUMS" || die "could not fetch Debian's SHA512SUMS"
	grep -qE "[ /]$NAME\$" "$WORK/SHA512SUMS" || die "$NAME is not listed in Debian's current SHA512SUMS"
	(cd "$(dirname "$TARBALL")" && grep -E "[ /]$NAME\$" "$WORK/SHA512SUMS" | sed "s| \./| |" | sha512sum -c --quiet) \
		|| die "$NAME does not match Debian's SHA512SUMS"
	msg "base $NAME verified (Debian SHA512SUMS)"
fi

IMG=$WORK/build.img
rm -f "$IMG"
tar -xJOf "$TARBALL" > "$IMG"
[ "$(stat -c %s "$IMG")" -gt 1000000000 ] || die "unpacked image looks too small"

# Root filesystem = the Linux (83) partition
START=$(/sbin/sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
[ -n "$START" ] || die "no Linux partition in image"
FS="$IMG?offset=$((START * 512))"

# ---- 2. temporary build key (offline, no root needed) -----------------------
rm -f "$WORK/build_key" "$WORK/build_key.pub" "$WORK/known_hosts"
ssh-keygen -q -t ed25519 -N '' -C hurd-relay-build -f "$WORK/build_key"
/sbin/debugfs -w "$FS" >/dev/null 2>&1 <<EOF
mkdir /root/.ssh
write $WORK/build_key.pub /root/.ssh/authorized_keys
sif /root/.ssh mode 040700
sif /root/.ssh uid 0
sif /root/.ssh gid 0
sif /root/.ssh/authorized_keys mode 0100600
sif /root/.ssh/authorized_keys uid 0
sif /root/.ssh/authorized_keys gid 0
EOF
/sbin/debugfs -R "stat /root/.ssh/authorized_keys" "$FS" 2>/dev/null | grep -q 'Mode:  0600' \
	|| die "could not inject build key"
msg "build key injected"

# ---- 3. boot and provision ----------------------------------------------------
rm -f "$MON" "$WORK/qemu.pid"
qemu-system-x86_64 -enable-kvm -M q35 -cpu host -smp 1 -m 1G \
	-drive file="$IMG",format=raw,cache=writeback \
	-netdev user,id=n0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22 -device e1000,netdev=n0 \
	-display none -vga std -monitor unix:"$MON",server,nowait \
	-pidfile "$WORK/qemu.pid" -daemonize
cleanup() { [ -S "$MON" ] && echo quit | nc -U -q1 "$MON" >/dev/null 2>&1 || true; }
trap cleanup EXIT

SSH="ssh -p $SSH_PORT -i $WORK/build_key -o UserKnownHostsFile=$WORK/known_hosts \
	-o StrictHostKeyChecking=no -o BatchMode=yes -o ConnectTimeout=10 root@127.0.0.1"
msg "waiting for the VM"
sleep 40
i=0; until $SSH true 2>/dev/null; do
	i=$((i + 1)); [ $i -lt 30 ] || die "VM did not come up on SSH"; sleep 10
done

msg "provisioning"
tar -C "$HERE/overlay" -cf - . | $SSH 'rm -rf /tmp/overlay && mkdir /tmp/overlay && tar -C /tmp/overlay -xf -'
if [ -n "${DEBS:-}" ]; then	# extra local .debs (e.g. from build-tor-deb.sh)
	ls "$DEBS"/*.deb >/dev/null 2>&1 || die "DEBS=$DEBS has no .deb files"
	msg "adding local packages: $(cd "$DEBS" && echo *.deb)"
	tar -C "$DEBS" -cf - $(cd "$DEBS" && echo *.deb) | $SSH 'rm -rf /tmp/debs && mkdir /tmp/debs && tar -C /tmp/debs -xf -'
fi
$SSH "cat > /tmp/provision.sh" < "$HERE/provision.sh"
$SSH "BASE_IMAGE=$NAME sh /tmp/provision.sh" || die "provisioning failed"

msg "waiting for the VM to halt"
i=0; while [ -e "$WORK/qemu.pid" ] && kill -0 "$(cat "$WORK/qemu.pid" 2>/dev/null)" 2>/dev/null; do
	i=$((i + 1)); [ $i -lt 90 ] || die "VM did not halt cleanly within 3 minutes"
	sleep 2
done
trap - EXIT

# ---- 4. verify the scrub offline, then package --------------------------------
/sbin/e2fsck -fy "$FS" >/dev/null 2>&1 || true
/sbin/e2fsck -fn "$FS" >/dev/null 2>&1 || die "filesystem not clean after build"
for p in /root/.ssh /etc/ssh/ssh_host_ed25519_key /var/lib/tor/keys /home/demo; do
	/sbin/debugfs -R "stat $p" "$FS" 2>&1 | grep -q 'File not found' || die "scrub failed: $p still present"
done
/sbin/debugfs -R "stat /usr/local/sbin/hurd-relay-firstboot" "$FS" 2>&1 | grep -q 'Mode:  0755' \
	|| die "firstboot script missing from image"
/sbin/debugfs -R "cat /etc/shadow" "$FS" 2>/dev/null | awk -F: '$2=="" {print "empty password: " $1; bad=1} END {exit bad}' \
	|| die "account with empty password left in image"
msg "scrub verified"

# Free blocks still hold deleted data (purged packages, the upgrade's .debs),
# which xz can't compress. Rebuild the image with only the used blocks of the
# root filesystem copied; everything else is zeros (and sparse on disk).
msg "zeroing free space"
SLIM=$WORK/slim.img
rm -f "$SLIM"
truncate -s "$(stat -c %s "$IMG")" "$SLIM"
dd if="$IMG" of="$SLIM" bs=1M count=$((START * 512)) iflag=count_bytes conv=sparse,notrunc status=none  # MBR + swap
/sbin/e2image -ra -o $((START * 512)) -O $((START * 512)) "$IMG" "$SLIM" >/dev/null 2>&1 \
	|| die "e2image copy failed"
/sbin/e2fsck -fn "$SLIM?offset=$((START * 512))" >/dev/null 2>&1 || die "filesystem not clean after zeroing"
mv "$SLIM" "$IMG"

OUTNAME=hurd-relay-amd64-$BASE_DATE-$(date -u +%Y%m%d).img
# never overwrite an earlier build (e.g. a released image) from the same day
n=1; base=${OUTNAME%.img}
while [ -e "$OUT/$OUTNAME.xz" ]; do n=$((n + 1)); OUTNAME=$base-$n.img; done
msg "compressing to out/$OUTNAME.xz"
xz -T0 -6 -c "$IMG" > "$OUT/$OUTNAME.xz"
(cd "$OUT" && sha512sum "$OUTNAME.xz" > "$OUTNAME.xz.sha512")
rm -f "$IMG" "$WORK/build_key" "$WORK/build_key.pub" "$WORK/known_hosts" "$WORK/SHA512SUMS"
ls -lh "$OUT/$OUTNAME.xz"
msg "done"
