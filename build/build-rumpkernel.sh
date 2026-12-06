#!/bin/sh
# build-rumpkernel.sh - build rumpkernel 0~20250111-11~virtio9 in the build VM.
#
# Prepares the salsa packaging tree (c58606796 + patches/rumpkernel/0001-0005
# + the local ~virtio9 version), copies it into the build VM, runs
# vm-rump-build.sh there and copies the .debs back to $WORK/debs/virtio9.
#
# Settings: WORK (default ~/hurd-build, as for build-vm.sh), RUMP_GIT.
# VIOIF=1 also applies patches/rumpkernel/0006 (virtio-net, experimental):
# version 0~20250111-11~virtio9+vioif1, .debs in $WORK/debs/vioif1.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
TOP=$(dirname "$HERE")
WORK=${WORK:-$HOME/hurd-build}
export WORK
RUMP_GIT=${RUMP_GIT:-https://salsa.debian.org/hurd-team/rumpkernel.git}
RUMP_BASE=c58606796
BVM="sh $HERE/build-vm.sh"
SRC=$WORK/rumpkernel-src-virtio9
OUT=$WORK/debs/virtio9 BR=virtio9
[ "${VIOIF:-0}" = 1 ] && OUT=$WORK/debs/vioif1 BR=virtio9-vioif1

if [ ! -d "$SRC/.git" ]; then
    git clone -q "$RUMP_GIT" "$SRC"
fi
cd "$SRC"
if ! git rev-parse -q --verify "refs/heads/$BR" >/dev/null; then
    git checkout -q -b "$BR" "$RUMP_BASE"
    git -c user.name=build -c user.email=build@localhost \
        am -q "$TOP"/patches/rumpkernel/000[1-5]-*.patch
    # Local version: 0~20250111-11 (UNRELEASED) -> 0~20250111-11~virtio9
    sed -i '1s/^rumpkernel (0~20250111-11)/rumpkernel (0~20250111-11~virtio9)/' debian/changelog
    git -c user.name=build -c user.email=build@localhost \
        commit -q -am "Local version 0~20250111-11~virtio9"
    if [ "$BR" = virtio9-vioif1 ]; then
        git -c user.name=build -c user.email=build@localhost \
            am -q "$TOP"/patches/rumpkernel/0006-*.patch
    fi
else
    git checkout -q "$BR"
fi
head -1 debian/changelog

$BVM start </dev/null
$BVM ssh 'rm -rf /root/v9; mkdir -p /root/v9' </dev/null
tar cf - --exclude=.git --transform 's|^\.|rumpkernel|' . | $BVM ssh 'tar xf - -C /root/v9'
$BVM ssh 'sh -s' < "$HERE/vm-rump-build.sh" > "$WORK/rump-build9.log" 2>&1 || true
mkdir -p "$OUT"
if grep -q RUMP-BUILD-OK "$WORK/rump-build9.log"; then
    $BVM ssh 'cd /root/v9 && tar cf - *.deb *.udeb *.buildinfo *.changes' </dev/null | tar xf - -C "$OUT"
    echo RUMP9-OK; ls "$OUT"
else
    echo RUMP9-FAILED; tail -40 "$WORK/rump-build9.log"; exit 1
fi
