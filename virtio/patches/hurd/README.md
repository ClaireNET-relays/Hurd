# rumpdisk virtio-scsi patch

> **Superseded** by [`../../upstream-patches/`](../../upstream-patches/) and [`../../BUILDING.md`](../../BUILDING.md), which build the current `~virtio11` packages. This page describes the earlier interim patches (`~virtio3` to `~virtio8`).

`rumpdisk-virtio.patch` is a quilt patch for Debian's `hurd` 0.9.git20261028-4
(checked: applies cleanly on top of the existing debian/patches series).

## What it changes
- `rumpdisk/Makefile`: adds `rumpdev_pci_virtio rumpdev_virtio_vioscsi rumpdev_scsipi`
  to `RUMPSATA`, so the static boot-time rumpdisk links them `--whole-archive`
  (scsipi was only in `RUMPEXTRA`, i.e. not whole-archive, so `scsibus`/`sd`
  would not have attached under vioscsi).
- `rumpdisk/block-rump.c`: the SATA build only accepted `wd`, `ld`, `cd`.
  Disks behind vioscsi are `sd0`, so `sd` is now accepted in both builds.
  Without this, rumpdisk would find the disk but refuse to open `sd0`.

## Applying in the build VM
```sh
apt-get source hurd && cd hurd-0.9.git20261028
cp rumpdisk-virtio.patch debian/patches/ && echo rumpdisk-virtio.patch >> debian/patches/series
dch -v 1:0.9.git20261028-4.1~virtio6 "rumpdisk: virtio-scsi support"
patch -p1 < debian-control.diff   # Build-Depends on the ~virtio3 rumpkernel
patch -p1 < debian-postinst.diff  # postinst re-creates old-style /dev/sd* nodes
DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc
```
Needs the rebuilt rumpkernel .debs (0~20250111-10.1~virtio3: ppb bridge and ata/scsipi dedup patches) installed first:
`librumpdev-pci-dev` (librumpdev_pci_virtio) and `librumpdev-disk-dev`
(librumpdev_virtio_vioscsi), with runtime libs in librumpdev-pci0 / librumpdev-disk0.

## Boot test (one run)
1. Install the new `hurd` .deb in the image (it carries `/hurd/rumpdisk.static`),
   With debian-postinst.diff (~virtio6) the postinst re-creates old-style sd nodes;
   with ~virtio5 run `cd /dev && /sbin/MAKEDEV $(ls -d sd*)` in the booted guest.
2. Change root from `wd0` to `sd0`: in `/boot/grub/grub.cfg`
   `root=part:2:device:wd0` -> `sd0`, and `/etc/fstab` `/dev/wd0s2` -> `/dev/sd0s2`.
3. `MACHINE=q35 DISK=virtio-scsi SNAPSHOT=1 ./test-boot.sh virtio-scsi`
   (new `DISK=virtio-scsi` mode in run-hurd.sh: modern-only virtio-scsi, 1af4:1048).
4. Check `hurd-serial.log` for the vioscsi/scsibus/sd0 attach lines.

## Things that may still bite
- `rumpdisk_device_init` disables itself if gnumach already has an `sd0`
  (gnumach's own AHCI driver). On q35 the AHCI controller only has the CD,
  so this should be fine, but watch for "Kernel is already driving a SATA
  device" in the log.
- Interrupts: rump only does INTx; virtio_pci.c has an INTx path.
- 64-bit memory BAR of the modern device through libpciaccess.
