#!/bin/sh
# build-hurd.sh - build hurd 1:0.9.git20261028-5~virtio11 in the build VM.
#
# Prepares the salsa packaging tree (dee55e8f4 + patches/hurd/0001 and 0002),
# copies it and the ~virtio9 rumpkernel .debs into the build VM, runs
# vm-hurd-build.sh there and copies the .debs back to $WORK/debs/virtio11.
#
# Settings: WORK (default ~/hurd-build), HURD_GIT.
# VIOIF=1 builds against the VIOIF=1 rumpkernel and also applies
# patches/hurd/0003 and 0004 (vioif and optional IPv6 multicast):
# 1:0.9.git20261028-5~virtio11+vioif2, .debs in $WORK/debs/vioif2.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(dirname "$HERE")
WORK=${WORK:-$HOME/hurd-build}
export WORK
HURD_GIT=${HURD_GIT:-https://salsa.debian.org/hurd-team/hurd.git}
HURD_BASE=dee55e8f4
BVM="sh $HERE/build-vm.sh"
SRC=$WORK/hurd-src
RUMPDEBS=$WORK/debs/virtio9
OUT=$WORK/debs/virtio11 BR=virtio11 RV=virtio9
[ "${VIOIF:-0}" = 1 ] && RUMPDEBS=$WORK/debs/vioif1 OUT=$WORK/debs/vioif2 BR=virtio11-vioif2 RV=virtio9+vioif1

ls "$RUMPDEBS"/librump*-dev_0~20250111-11~${RV}_hurd-amd64.deb >/dev/null \
    || { echo "build the rumpkernel debs first (build-rumpkernel.sh)"; exit 1; }
if [ ! -d "$SRC/.git" ]; then
    git clone -q "$HURD_GIT" "$SRC"
fi
cd "$SRC"
if ! git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then
    git checkout -q -b "$BR" "$HURD_BASE"
    git -c user.name=build -c user.email=build@localhost am -q \
        "$TOP"/patches/hurd/0001-*.patch \
        "$TOP"/patches/hurd/0002-*.patch
    if [ "$BR" = virtio11-vioif2 ]; then
        git -c user.name=build -c user.email=build@localhost am -q \
            "$TOP"/patches/hurd/0003-*.patch \
            "$TOP"/patches/hurd/0004-*.patch
    fi
else
    git checkout -q "$BR"
fi
head -1 debian/changelog
tail -2 debian/patches/series

$BVM start </dev/null
$BVM ssh 'rm -rf /root/v11; mkdir -p /root/v11' </dev/null
( cd "$RUMPDEBS" && tar cf - librump*~${RV}_hurd-amd64.deb ) | $BVM ssh 'tar xf - -C /root/v11'
tar cf - --exclude=.git --transform 's|^\.|hurd|' . | $BVM ssh 'tar xf - -C /root/v11 && ls /root/v11/hurd | head -3'
$BVM ssh 'sh -s' < "$HERE/vm-hurd-build.sh" > "$WORK/hurd-build11.log" 2>&1 || true
mkdir -p "$OUT"
if grep -q HURD-BUILD-OK "$WORK/hurd-build11.log"; then
    $BVM ssh 'cd /root/v11 && tar cf - hurd*.deb hurd*.udeb *.buildinfo *.changes inet_accept.dis' </dev/null | tar xf - -C "$OUT"
    echo HURD11-OK; ls "$OUT"
else
    echo HURD11-FAILED
    grep -nE "error:|Error [0-9]|undefined reference|dpkg-buildpackage: error" "$WORK/hurd-build11.log" | head -40
    echo "--- last lines of $WORK/hurd-build11.log"
    tail -15 "$WORK/hurd-build11.log"
    exit 1
fi
sed -n '1,20p' "$WORK/hurd-build11.log"
tail -25 "$WORK/hurd-build11.log"
