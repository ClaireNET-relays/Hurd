# hurd-build.sh - runs inside the build VM (fed on stdin by run-build-hurd.sh):
# install the ~virtio9 rumpkernel .debs, check the two pfinet patches apply,
# build the hurd tree in /root/v11/hurd and check the patched pfinet objects.
# The .debs land in /root/v11.
#
# This is the hurd-build11.sh used for the virtio11 release, plus the
# rumpkernel install step from hurd-build9.sh (the virtio11 build ran in a VM
# that already had those packages installed).
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
cd /root/v11
apt-get install -y -q --allow-downgrades $(ls /root/v11/librump*~virtio9_*.deb) > /root/v11/rump-install.log 2>&1 \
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
echo "--- inet_accept disassembly (deb build): ECONNABORTED=103 (0x67) checks"
objdump -d --no-show-raw-insn build-deb/pfinet/af_inet.o | awk '/<inet_accept>:/,/^$/' > /root/v11/inet_accept.dis
grep -cE '0x67|\$0xffffff99' /root/v11/inet_accept.dis
grep -nE '0xffffff99|\$0x7,|cmpb? +\$0x7' /root/v11/inet_accept.dis | head
echo HURD-BUILD-OK
ls -1 /root/v11/*.deb
