# rump-build.sh - runs inside the build VM (fed on stdin by
# run-build-rumpkernel.sh): build the rumpkernel tree in /root/v9/rumpkernel.
# The .debs land in /root/v9.
set -eu
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
df -h / | tail -1
cd /root/v9/rumpkernel
dpkg-parsechangelog -S Version
date
DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc
date
echo RUMP-BUILD-OK
ls -1 /root/v9/*.deb
