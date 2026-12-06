# guest-install.sh - runs inside a test image booted by testimg.sh (SATA, root wd0),
# fed on stdin by mk-test.sh: install the .debs in /root/newdebs and show the
# disk nodes the hurd postinst made. This is the guest10.sh used for virtio10
# and virtio11.
set -e
export DEBIAN_FRONTEND=noninteractive LC_ALL=C
echo "--- before install"; for d in sd0 sd0s1 sd0s2 ld0 ld0s1 ld0s2; do printf '%-6s ' $d; showtrans /dev/$d 2>&1 || true; done
apt-get install -y -q --allow-downgrades /root/newdebs/*.deb > /root/install10.log 2>&1; echo "apt exit $?"
grep -iE "error|MAKEDEV|warn" /root/install10.log | head
dpkg -l hurd hurd-libs0.3 hurd-dev 'librump*' | awk '/^ii/ {print $2, $3}'
echo "--- after install (postinst only, no manual MAKEDEV)"; for d in sd0 sd0s1 sd0s2 ld0 ld0s1 ld0s2 ld0s3 ld0s4 wd0s2 cd0; do printf '%-6s ' $d; showtrans /dev/$d 2>&1 || true; done
grep -q "console=com0" /boot/grub/grub.cfg || sed -i "/^[[:space:]]*multiboot[[:space:]].*gnumach/s|root=part:2:device:wd0|root=part:2:device:wd0 console=com0|" /boot/grub/grub.cfg
grep "^[[:space:]]*multiboot" /boot/grub/grub.cfg | head -1
sync
