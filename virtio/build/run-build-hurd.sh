#!/bin/sh
# run-build-hurd.sh - build hurd 1:0.9.git20261028-5~virtio11 in the build VM.
#
# Host side. Prepares the salsa packaging tree (dee55e8f4 +
# upstream-patches/hurd-debian/0001 + hurd-debian-0002 from this directory),
# copies it and the ~virtio9 rumpkernel .debs into the build VM, runs
# hurd-build.sh there and copies the .debs back to $WORK/debs/virtio11.
#
# This is the run-build11.sh used for the virtio11 release, with the paths
# made settable and the tree preparation added.
#
# Settings: WORK (default ~/hurd-virtio), HURD_GIT.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
VIRTIO=$(dirname "$HERE")
WORK=${WORK:-$HOME/hurd-virtio}
export WORK
HURD_GIT=${HURD_GIT:-https://salsa.debian.org/hurd-team/hurd.git}
HURD_BASE=dee55e8f4
BVM="sh $VIRTIO/build-machine/build-vm.sh"
SRC=$WORK/hurd-virtio11
RUMPDEBS=$WORK/debs/virtio9
OUT=$WORK/debs/virtio11

ls "$RUMPDEBS"/librump*-dev_0~20250111-11~virtio9_hurd-amd64.deb >/dev/null \
    || { echo "build the rumpkernel debs first (run-build-rumpkernel.sh)"; exit 1; }
if [ ! -d "$SRC/.git" ]; then
    git clone -q "$HURD_GIT" "$SRC"
fi
cd "$SRC"
if ! git rev-parse -q --verify refs/heads/virtio11 >/dev/null; then
    git checkout -q -b virtio11 "$HURD_BASE"
    git -c user.name=build -c user.email=build@localhost am -q \
        "$VIRTIO"/upstream-patches/hurd-debian/0001-*.patch \
        "$HERE"/hurd-debian-0002-*.patch
fi
head -1 debian/changelog
tail -2 debian/patches/series

$BVM start </dev/null
$BVM ssh 'rm -rf /root/v11; mkdir -p /root/v11' </dev/null
( cd "$RUMPDEBS" && tar cf - librump*~virtio9_hurd-amd64.deb ) | $BVM ssh 'tar xf - -C /root/v11'
tar cf - --exclude=.git --transform 's|^\.|hurd|' . | $BVM ssh 'tar xf - -C /root/v11 && ls /root/v11/hurd | head -3'
$BVM ssh 'sh -s' < "$HERE/hurd-build.sh" > "$WORK/hurd-build11.log" 2>&1 || true
mkdir -p "$OUT"
if grep -q HURD-BUILD-OK "$WORK/hurd-build11.log"; then
    $BVM ssh 'cd /root/v11 && tar cf - hurd*.deb hurd*.udeb *.buildinfo *.changes inet_accept.dis' </dev/null | tar xf - -C "$OUT"
    echo HURD11-OK; ls "$OUT"
else
    echo HURD11-FAILED
    grep -nE "error:|Error [0-9]|undefined reference|dpkg-buildpackage: error" "$WORK/hurd-build11.log" | head -40
    exit 1
fi
sed -n '1,20p' "$WORK/hurd-build11.log"
tail -25 "$WORK/hurd-build11.log"
