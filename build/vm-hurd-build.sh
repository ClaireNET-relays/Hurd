# vm-hurd-build.sh - runs inside the build VM (fed on stdin by build-hurd.sh):
# install the ~virtio9 rumpkernel .debs, check the two pfinet patches apply,
# build the hurd tree in /root/v11/hurd and check the patched pfinet objects.
# The .debs land in /root/v11.
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
cd /root/v11
apt-get install -y -q --allow-downgrades $(ls /root/v11/librump*~virtio9*_hurd-amd64.deb) > /root/v11/rump-install.log 2>&1 \
    || { tail -30 /root/v11/rump-install.log; exit 1; }
dpkg -l 'librump*' hurd | awk '/^ii/ {print $2, $3}'
df -h / | tail -1
cd /root/v11/hurd
dpkg-parsechangelog -S Version
echo "--- quilt check"
command -v quilt >/dev/null || apt-get install -y -q quilt >/dev/null
export QUILT_PATCHES=debian/patches
quilt push -a 2>&1 | grep -E "^Applying|^Now at|FAILED|Hunk|fuzz|offset" | tail -6
grep -n "define RT_HASH_DIVISOR" pfinet/linux-src/include/net/route.h
grep -n "reset while it was waiting" pfinet/linux-src/net/ipv4/af_inet.c
quilt pop -a 2>&1 | tail -1
rm -rf .pc
date
# -d: the packaging build-depends on rumpkernel >= 0~20250111-11, and the
# local ~virtio9 version sorts just below it.
DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc -d
date
echo "--- patched objects check"
for d in build-deb build-udeb build-prof; do nm -S $d/pfinet/route.o | grep -w rt_hash_table | sed "s|^|$d/pfinet/route.o: |"; done
nm -S build-deb/pfinet/pfinet | grep -w rt_hash_table | sed "s|^|build-deb/pfinet/pfinet: |"
# pfinet returns Hurd errnos: -ECONNABORTED is -0x40000035 = 0xbfffffcb.
echo "--- inet_accept disassembly (deb build): -ECONNABORTED (0xbfffffcb) and TCP_CLOSE (7) checks"
objdump -d --no-show-raw-insn build-deb/pfinet/af_inet.o | awk '/<inet_accept>:/,/^$/' > /root/v11/inet_accept.dis
grep -nE '\$0xbfffffcb|\$0x7,' /root/v11/inet_accept.dis | head
grep -q '\$0xbfffffcb' /root/v11/inet_accept.dis \
    || { echo "inet_accept: no -ECONNABORTED, pfinet accept() fix missing"; exit 1; }
echo "--- rumpnet libraries (virtio/vioif with VIOIF=1)"
objdump -p build-deb/rumpnet/rumpnet | grep NEEDED | grep -E "virtio|vioif" || echo "  none"
echo HURD-BUILD-OK
ls -1 /root/v11/*.deb
