#!/bin/sh
# mk-test.sh [V] - make boot-test images for build V (default virtio11) from the
# build VM's disk: copy buildvm.img, install the new hurd, hurd-libs0.3 and
# hurd-dev .debs in it (booted writable on SATA by testimg.sh), then make an
# sd0 (virtio-scsi) and an ld0 (virtio-blk) root copy with setroot2.sh.
# Result: $WORK/testN.img (root wd0), testNsd.img (sd0), testNld.img (ld0).
#
# This is the mk-test11.sh used for the virtio11 release, for one build at a
# time and with the paths made settable. The build VM must have the
# ~virtio9 rumpkernel packages installed (run-build-hurd.sh does that).
set -eu
export PATH="$PATH:/sbin:/usr/sbin"
HERE=$(cd "$(dirname "$0")" && pwd)
VIRTIO=$(dirname "$HERE")
WORK=${WORK:-$HOME/hurd-virtio}
export WORK
V=${1:-virtio11}
T=$WORK/test${V#virtio}
cd "$WORK"
sh "$VIRTIO/build-machine/build-vm.sh" stop </dev/null
cp --sparse=always buildvm.img "$T.img"
sh "$HERE/fsck.sh" "$T.img" y >/dev/null 2>&1 || true
sh "$HERE/testimg.sh" boot "$T.img" </dev/null
( cd debs/$V && tar cf - hurd_*~${V}_hurd-amd64.deb hurd-libs0.3_*~${V}_hurd-amd64.deb hurd-dev_*~${V}_hurd-amd64.deb ) \
  | sh "$HERE/testimg.sh" ssh 'rm -rf /root/newdebs; mkdir /root/newdebs; tar xf - -C /root/newdebs; ls /root/newdebs'
echo "===== $T.img"
sed "s/install10/install-$V/" "$HERE/guest-install.sh" | sh "$HERE/testimg.sh" ssh 'sh -s'
sh "$HERE/testimg.sh" halt </dev/null
sh "$HERE/fsck.sh" "$T.img" y >/dev/null 2>&1 || true
sh "$HERE/fsck.sh" "$T.img" | tail -1
cp --sparse=always "$T.img" "${T}sd.img"
sh "$HERE/setroot2.sh" "${T}sd.img" wd0 sd0
cp --sparse=always "$T.img" "${T}ld.img"
sh "$HERE/setroot2.sh" "${T}ld.img" wd0 ld0
echo MKTEST-OK
