#!/bin/sh
# run-build-rumpkernel.sh - build rumpkernel 0~20250111-11~virtio9 in the build VM.
#
# Host side. Prepares the salsa packaging tree (c58606796 + the five
# upstream-patches/rumpkernel-debian patches + the local ~virtio9 version),
# copies it into the build VM, runs rump-build.sh there and copies the
# .debs back to $WORK/debs/virtio9.
#
# The virtio9 debs were built with rump-build.sh in the VM from exactly this
# tree; the host-side clone/copy steps were done by hand at the time, and
# this script repeats them.
#
# Settings: WORK (default ~/hurd-virtio, as for build-vm.sh), RUMP_GIT.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
VIRTIO=$(dirname "$HERE")
WORK=${WORK:-$HOME/hurd-virtio}
export WORK
RUMP_GIT=${RUMP_GIT:-https://salsa.debian.org/hurd-team/rumpkernel.git}
RUMP_BASE=c58606796
BVM="sh $VIRTIO/build-machine/build-vm.sh"
SRC=$WORK/rumpkernel-virtio9
OUT=$WORK/debs/virtio9

if [ ! -d "$SRC/.git" ]; then
    git clone -q "$RUMP_GIT" "$SRC"
fi
cd "$SRC"
if ! git rev-parse -q --verify refs/heads/virtio9 >/dev/null; then
    git checkout -q -b virtio9 "$RUMP_BASE"
    git -c user.name=build -c user.email=build@localhost \
        am -q "$VIRTIO"/upstream-patches/rumpkernel-debian/000[1-5]-*.patch
    # Local version: 0~20250111-11 (UNRELEASED) -> 0~20250111-11~virtio9
    sed -i '1s/^rumpkernel (0~20250111-11)/rumpkernel (0~20250111-11~virtio9)/' debian/changelog
    git -c user.name=build -c user.email=build@localhost \
        commit -q -am "Local version 0~20250111-11~virtio9"
fi
head -1 debian/changelog

$BVM start </dev/null
$BVM ssh 'rm -rf /root/v9; mkdir -p /root/v9' </dev/null
tar cf - --exclude=.git --transform 's|^\.|rumpkernel|' . | $BVM ssh 'tar xf - -C /root/v9'
$BVM ssh 'sh -s' < "$HERE/rump-build.sh" > "$WORK/rump-build9.log" 2>&1 || true
mkdir -p "$OUT"
if grep -q RUMP-BUILD-OK "$WORK/rump-build9.log"; then
    $BVM ssh 'cd /root/v9 && tar cf - *.deb *.udeb *.buildinfo *.changes' </dev/null | tar xf - -C "$OUT"
    echo RUMP9-OK; ls "$OUT"
else
    echo RUMP9-FAILED; tail -40 "$WORK/rump-build9.log"; exit 1
fi
