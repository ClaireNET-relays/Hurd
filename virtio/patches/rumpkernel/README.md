# rumpkernel: virtio-scsi / virtio-blk support

> **Superseded** by [`../../upstream-patches/`](../../upstream-patches/) and [`../../BUILDING.md`](../../BUILDING.md), which build the current `~virtio11` packages. This page describes the earlier interim patches (`~virtio3` to `~virtio8`).

Against Debian's rumpkernel packaging, salsa hurd-team/rumpkernel `master`
(tag debian/0_20250111-10).

- `0001-rumpkernel-enable-virtio.patch`: the packaging change meant for
  upstream. Adds `debian/patches/virtio-rump.diff` (end of `series`) and the
  install-file entries.
- `0002-local-version.patch`: changelog entry for local builds only,
  version `0~20250111-10.1~virtio1`.
- `0003-rump-ppb-and-virtio2.patch`: adds `debian/patches/rump-ppb.diff` (PCI-PCI
  bridges in rump libpci, so devices behind PCIe root ports are probed) and
  bumps the local version to `0~20250111-10.1~virtio2`.
- `0004-ata-scsipi-dedup-and-virtio3.patch`: adds `debian/patches/ata-scsipi-dedup.diff`
  (right after ata-rump.diff) so libata no longer bundles cd.c/atapi_base.c or
  declares atapibus/cd/sd; libscsipi provides them. Local version
  `0~20250111-10.1~virtio3`.
- `virtio-rump.diff`: the quilt patch on its own, with a description of each fix.

Apply: `git am 0001-*.patch 0002-*.patch 0003-*.patch 0004-*.patch` in a salsa checkout, then build on
hurd-amd64 with `DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc`.

## Where the libraries land
| Library | -dev package | runtime |
|---|---|---|
| librumpdev_pci_virtio | librumpdev-pci-dev | librumpdev-pci0 (+udeb) |
| librumpdev_virtio_vioscsi | librumpdev-disk-dev | librumpdev-disk0 (+udeb) |
| librumpdev_virtio_ld | librumpdev-disk-dev | librumpdev-disk0 |

librumpdev_virtio_ld no longer carries ld.c: link librumpdev_ld with it.

## What was verified (Linux amd64 host build, same flags as debian/rules)
- tools + rump kernel built; libpci, libpci_virtio, libvirtio_vioscsi,
  libvirtio_ld, libpci_ld built from the patched tree.
- `librumpdev_pci_virtio.so` defines `virtio_pci_ca` and `virtio_cd`.
- Whole-archive link of rump, rumpvfs, rumpdev, disk, scsipi, ld, nvme,
  ld_nvme, pci, pci_virtio, virtio_vioscsi, virtio_ld `_pic.a`: no multiple
  definitions, and the only undefined rump symbols are the fifofs ones from
  rumpvfs.

With rump-ppb.diff applied, libpci builds with ppb.c, `librumpdev_pci.so`
defines `ppb_ca`/`ppb_cd`, and the whole-archive link above is still clean.

With ata-scsipi-dedup.diff, libata, libscsipi, libpci_ahcisata and
libpci_piixide build, and a whole-archive link that also includes ata,
scsipi, ahcisata and piixide has no duplicates and no unresolved atapi_*
symbols (each of atapibus/cd/sd/wd/atabus/scsibus is defined once).

Not yet verified: a hurd-amd64 build, and booting against a real virtio
device (INTx under Hurd's rump PCI layer).
