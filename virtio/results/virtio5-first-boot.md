# virtio-scsi on Debian GNU/Hurd: working build (2026-11-29)

Debian GNU/Hurd amd64 boots to login from a **modern-only virtio-scsi disk
(1af4:1048) behind a PCIe root port on QEMU q35**.

## Packages (built in the KVM build VM)
- rumpkernel `0~20250111-10.1~virtio3`
- hurd `1:0.9.git20261028-4.1~virtio5`

## Patches
- rumpkernel: `patches/rumpkernel/0001…0004`
  - 0001: enable pci_virtio / virtio_vioscsi / virtio_ld; add virtio_pci.c (modern virtio) to libpci_virtio
  - 0002: local version
  - 0003: attach PCI-PCI bridges (ppb) in rump libpci (source: `patches/rumpkernel/src/rump-ppb.diff`)
  - 0004: libata no longer duplicates libscsipi's ATAPI code (source: `patches/rumpkernel/src/ata-scsipi-dedup.diff`)
- hurd: `patches/hurd/rumpdisk-virtio.patch` (quilt) + `debian-control.diff` (Build-Depends on ~virtio3)
  - rumpdisk/Makefile: link pci_virtio, virtio_vioscsi, scsipi whole-archive
  - rumpdisk/block-rump.c: accept `sd` names; retry `sd` opens on ENXIO (race fix)
  - sutils/MAKEDEV.sh: route `sd*` through `@/dev/disk:` like `wd*`/`cd*`

## Race fix (interim)
`rumpdisk/block-rump.c`: `rumpdisk_device_init()` sets `settle_deadline = now + DISK_SETTLE_SECS (15)`
after `rump_init()`. In `rumpdisk_device_open()`, if `rump_sys_open` fails with ENXIO, the name
starts with `sd` and the deadline hasn't passed, it logs `rumpdisk: waiting for sdN to attach`
and retries every 100 ms. Serial log: `scsibus0 at vioscsi0` at 3.78 s, `sd0` at 4.73 s.
Without it (~virtio4), ext2fs asked for sd0 ~20 ms before it attached.
Cleaner upstream fix: wait for rump autoconf (config_pending / scsibus discovery), also covering
vioscsi's late attach through its MODULE() hook.

## Required steps on an image
- After installing the hurd .deb, regenerate nodes in the booted guest: `cd /dev && /sbin/MAKEDEV $(ls -d sd*)`
- Root on sd0: `root=part:2:device:sd0` in grub.cfg, `/dev/sd0sN` in fstab
- Optional: `console=com0` on the multiboot line for a serial kernel log

## QEMU
ClaireNET-Hurd `run-hurd.sh` (main): `MACHINE=q35 DISK=virtio-scsi ./run-hurd.sh` (root port by
default; `ROOTPORT=0` puts the controller on bus 0). Raw:
```
-M q35 -device pcie-root-port,id=rp1,chassis=1 \
-device virtio-scsi-pci,id=scsi0,bus=rp1,disable-legacy=on,disable-modern=off \
-drive file=IMG,format=raw,if=none,id=d0 -device scsi-hd,drive=d0,bus=scsi0.0
```

## Results
| Boot | Result |
|---|---|
| q35 AHCI bus 0 + CD | login, CD via scsipi atapibus |
| q35 AHCI bus 0, no CD | login 21 s, no stall |
| q35 AHCI behind root port | login (`ppb0 … Root Port`, `pci1 at ppb0 bus 1`) |
| q35 virtio-scsi behind root port, root sd0 | login 24 s, swap + fsck OK, 100 MiB dd 0.53 s |

Success lines: `vioscsi0 at virtio0: features …<V1,INDIRECT_DESC>`, `virtio0: interrupting at …` (INTx),
`scsibus0 at vioscsi0`, `sd0 at scsibus0 target 0 lun 0: <QEMU, QEMU HARDDISK…>`, then ext2fs on
`part:2:device:sd0`.

## Not yet tested
A real VPS. (virtio-blk and the relay image are now tested; see the update below.)

## Update: ~virtio7 (async open, virtio-blk)
hurd `~virtio7` = rumpdisk-virtio.patch (async open: a not-yet-attached sdN/ldN open is answered
from a worker thread via `ds_device_open_reply()`, libmachdev no longer falls back to the kernel on
MIG_NO_REPLY) + rumpdisk-virtio-blk.patch + debian-postinst.diff (re-creates old-style /dev/sd* nodes).

| Boot | Result |
|---|---|
| AHCI, early `cat /dev/sd0` | wd0s2 open 0.4 s (was 14 s on ~virtio6), login 27 s vs 29 s baseline |
| virtio-scsi behind root port, root sd0s2 + swap sd0s1 | one "waiting for sd0", sd0 at 4.07 s, login 25 s, no duplicate ports, dd 248 MB/s |
| virtio-blk (1af4:1042) behind root port, root ld0s2 | ld0 at 4.01 s, login 28 s, dd 223 MB/s |

update-grub keeps `root=part:2:device:sd0`. virtio-blk nodes: `cd /dev && MAKEDEV ld0 ld0s1 ld0s2`.
Release build ~virtio8 adds only a reply-port deallocation on a failed delayed reply.
SMP: the 2-CPU gnumach hangs at "LAPIC timer configured on cpu1" on plain AHCI too, so it's unrelated to these patches.
