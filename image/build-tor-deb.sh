#!/bin/sh
# build-tor-deb.sh — build a newer upstream Tor as a hurd-amd64 .deb, for when
# Tor has released a version that Debian hasn't packaged yet.
#
#   ./build-tor-deb.sh 0.4.9.17
#
# 1. Downloads tor-VERSION.tar.gz from dist.torproject.org and checks it: the
#    SHA-256, and a good signature on the checksum file from one of the Tor
#    release keys pinned below.
# 2. Boots a throwaway VM from the pinned Debian base image (it has compilers)
#    and fetches Debian's current tor source package (apt verifies it).
# 3. Puts Debian's packaging on the new upstream source, adds the patches in
#    patches/tor/ (Hurd fixes Debian's tor lacks), and builds it as
#    VERSION-1+hurdrelay1. That sorts above Debian's older version and its
#    first upload of VERSION (-1), which lacks our patches, and below Debian's
#    next one (-2, or a newer upstream). The image holds tor and
#    tor-geoipdb, so apt doesn't switch to Debian's build, which lacks the
#    patches; the weekly upgrade logs when Debian has a newer one. Unhold
#    once Debian's tor has the fixes (or patches/tor/ is no longer needed).
#    TOR_DEBVER overrides the version.
#
# Output: out/debs/tor_VERSION-1+hurdrelay1_hurd-amd64.deb and tor-geoipdb_*.deb.
# To put them in the relay image: DEBS=out/debs ./build-image.sh
# Tests are skipped (nocheck): Tor's test suite is slow on Hurd. test-image.sh
# checks the result bootstraps as a relay.
# Needs: the same tools as build-image.sh, plus gpg. No root.
set -eu
V=${1:?usage: $0 TOR_VERSION   (e.g. 0.4.9.17)}
echo "$V" | grep -Eq '^[0-9]+(\.[0-9]+){3}$' || { echo "bad version: $V"; exit 2; }
DEBVER=${TOR_DEBVER:-$V-1+hurdrelay1}

# Tor release signing keys (https://support.torproject.org/little-t-tor/verify-little-t-tor/)
TOR_KEYS="2133BC600AB133E1D826D173FE43009C4607B1FB \
	B74417EDDF22AC9F9E90F49142E86A2A11F48D36 \
	1C1BC007A9F607AA8152C040BEA7B180B1491921"
PINNED_NAME=debian-hurd-amd64-20260314.img.tar.xz
PINNED_SHA512=0c6151e7a402c065ef337841a2586e5c6a9799955d4f25d454cb7c6e6d54e7e2d52768aea0874a794aa285089a085c3b99702de475bc2fc4f250a2ce5a9f6cf0

HERE=$(cd "$(dirname "$0")" && pwd)
IMAGES=${IMAGES:-$HERE/../images}
WORK=$HERE/work
SRC=$WORK/tor-src
OUT=$HERE/out/debs
SSH_PORT=${SSH_PORT:-2225}
MON=$WORK/torbuild-monitor.sock
mkdir -p "$SRC" "$OUT"
msg() { echo "build-tor-deb: $*"; }
die() { msg "ERROR: $*"; exit 1; }

# ---- 1. upstream source, verified -------------------------------------------
T=tor-$V.tar.gz
for f in $T $T.sha256sum $T.sha256sum.asc; do
	[ -s "$SRC/$f" ] || curl -fsSL -o "$SRC/$f" "https://dist.torproject.org/$f" || die "download failed: $f"
done
(cd "$SRC" && sha256sum -c --quiet "$T.sha256sum") || die "$T does not match its SHA-256"
GNUPGHOME=$(mktemp -d); export GNUPGHOME
for fp in $TOR_KEYS; do
	curl -fsSL "https://keys.openpgp.org/vks/v1/by-fingerprint/$fp" | gpg -q --import 2>/dev/null || true
done
good=$(gpg --status-fd 1 --verify "$SRC/$T.sha256sum.asc" "$SRC/$T.sha256sum" 2>/dev/null \
	| awk '/^\[GNUPG:\] VALIDSIG/ {print $NF}')
rm -rf "$GNUPGHOME"
ok=0; for fp in $good; do echo "$TOR_KEYS" | grep -qw "$fp" && ok=1; done
[ $ok = 1 ] || die "no good signature from a pinned Tor release key on $T.sha256sum"
msg "$T verified (SHA-256, signed by $(echo $good))"

# ---- 2. build VM from the pinned base ---------------------------------------
TARBALL=$IMAGES/$PINNED_NAME
if [ ! -f "$TARBALL" ]; then
	msg "downloading $PINNED_NAME"; mkdir -p "$IMAGES"
	curl -fSL -o "$TARBALL.part" "https://cdimage.debian.org/cdimage/ports/latest/hurd-amd64/$PINNED_NAME" \
		|| die "download failed (Debian may have rotated it out of latest/; copy it into $IMAGES)"
	mv "$TARBALL.part" "$TARBALL"
fi
echo "$PINNED_SHA512  $TARBALL" | sha512sum -c --quiet || die "base image does not match the pinned SHA-512"
IMG=$WORK/torbuild.img
rm -f "$IMG"
tar -xJOf "$TARBALL" | dd of="$IMG" bs=1M conv=sparse status=none
START=$(/sbin/sfdisk -d "$IMG" | awk -F'[=,]' '/type=83/ {gsub(/ /,"",$2); print $2; exit}')
FS="$IMG?offset=$((START * 512))"
rm -f "$WORK/torbuild_key" "$WORK/torbuild_key.pub" "$WORK/torbuild_known_hosts"
ssh-keygen -q -t ed25519 -N '' -C hurd-relay-torbuild -f "$WORK/torbuild_key"
/sbin/debugfs -w "$FS" >/dev/null 2>&1 <<EOF
mkdir /root/.ssh
write $WORK/torbuild_key.pub /root/.ssh/authorized_keys
sif /root/.ssh mode 040700
sif /root/.ssh uid 0
sif /root/.ssh gid 0
sif /root/.ssh/authorized_keys mode 0100600
sif /root/.ssh/authorized_keys uid 0
sif /root/.ssh/authorized_keys gid 0
EOF
rm -f "$MON" "$WORK/torbuild.pid"
qemu-system-x86_64 -enable-kvm -M q35 -cpu host -smp 1 -m 1G \
	-drive file="$IMG",format=raw,cache=writeback \
	-netdev user,id=n0,hostfwd=tcp:127.0.0.1:$SSH_PORT-:22 -device e1000,netdev=n0 \
	-display none -vga std -monitor unix:"$MON",server,nowait \
	-pidfile "$WORK/torbuild.pid" -daemonize
cleanup() { [ -S "$MON" ] && echo quit | nc -U -q1 "$MON" >/dev/null 2>&1 || true; rm -f "$IMG"; }
trap cleanup EXIT
SSH="ssh -p $SSH_PORT -i $WORK/torbuild_key -o UserKnownHostsFile=$WORK/torbuild_known_hosts \
	-o StrictHostKeyChecking=no -o BatchMode=yes -o ConnectTimeout=10 -o ServerAliveInterval=60 root@127.0.0.1"
msg "waiting for the build VM"
sleep 40
i=0; until $SSH true 2>/dev/null; do
	i=$((i + 1)); [ $i -lt 30 ] || die "VM did not come up on SSH"; sleep 10
done

# ---- 3. build -------------------------------------------------------------------
$SSH 'mkdir -p /root/build && cat > /root/build/'"$T" < "$SRC/$T"
tar -C "$HERE/../patches" -cf - --transform "s|^tor|tor-patches|" tor | $SSH 'tar -C /root/build -xf -'
msg "building tor $DEBVER in the VM (slow: about an hour on Hurd)"
$SSH "sh -s $V $DEBVER" <<'EOF' || die "build failed (see output above)"
set -eu
V=$1 DEBVER=$2
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
cd /root/build
printf 'Dpkg::Options { "--force-confdef"; "--force-confold"; };\n' > /etc/apt/apt.conf.d/90noprompt
echo "deb-src http://deb.debian.org/debian sid main" > /etc/apt/sources.list.d/sid-src.list
apt-get update -q
apt-get install -y -q --no-install-recommends dpkg-dev
apt-get source -q --download-only tor
dsc=$(ls tor_*.dsc | sort -V | tail -1)
echo "Debian packaging from $dsc"
dpkg-source -x "$dsc" debian-src >/dev/null
apt-get build-dep -y -q tor
tar -xzf "tor-$V.tar.gz"
cp "tor-$V.tar.gz" "tor_$V.orig.tar.gz"
cp -a debian-src/debian "tor-$V/"
cd "tor-$V"
mkdir -p debian/patches
for p in ../tor-patches/*.patch; do
	[ -e "$p" ] || continue
	cp "$p" debian/patches/ && basename "$p" >> debian/patches/series
	echo "adding patch $(basename "$p")"
done
{ printf 'tor (%s) unstable; urgency=medium\n\n' "$DEBVER"
  printf '  * Upstream %s for hurd-relay, on the packaging of %s.\n' "$V" "$(basename "$dsc" .dsc)"
  for p in ../tor-patches/*.patch; do [ -e "$p" ] && printf '  * %s\n' "$(basename "$p")"; done
  echo
  printf ' -- hurd-relay builder <hurd-relay@invalid>  %s\n\n' "$(date -R)"
  cat debian/changelog; } > debian/changelog.new
mv debian/changelog.new debian/changelog
df -h / | tail -1
DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc
cd ..; ls -l *.deb
EOF
for d in $($SSH 'cd /root/build && ls *.deb'); do
	$SSH "cat /root/build/$d" > "$OUT/$d"
done
$SSH 'setsid sh -c "sleep 2; halt" </dev/null >/dev/null 2>&1 &' || true
sleep 15
(cd "$OUT" && sha256sum ./*.deb > SHA256SUMS)
ls -l "$OUT"
msg "done. Build the relay image with: DEBS=out/debs ./build-image.sh"
