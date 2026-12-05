# Upstream-candidate patch series (v0.3-virtio9)

The patch set `v0.3-virtio9` was built from. It replaces the interim
`patches/` series for upstreaming. Nothing here has been sent upstream yet.

| Directory | Target | Applies to |
|---|---|---|
| `rumpkernel-debian/` | Debian rumpkernel packaging | salsa `hurd-team/rumpkernel` master (`c58606796`) with `git am` |
| `hurd-upstream/` | GNU Hurd, bug-hurd@gnu.org (`git send-email`), with `0000-cover-letter.patch` | upstream master (see note below) |
| `hurd-debian/` | Debian hurd packaging | salsa `hurd-team/hurd` master (`dee55e8f4`) with `git am` |

## What changed from the interim patches

- **Disk wait (#3):** virtio_pci, vioscsi and ld_virtio are module drivers. Rump
  initialized them only after the device faction's `config_finalize()`, so nothing
  waited for scsibus discovery. `rumpkernel-debian/0004` (`rump-driver-modules.diff`)
  calls `module_init_class(MODULE_CLASS_DRIVER)` before `config_finalize()`, as
  NetBSD's `configure()` does, so `rump_init()` returns only after sd0/ld0 attach.
  The rumpdisk settle deadline, async open thread and libmachdev `MIG_NO_REPLY`
  change are all dropped.
- `no-virtio-rump.diff` now only disables vioif/viornd, instead of a second patch
  re-enabling what it disabled.
- rumpdisk: `rumpdev_scsipi` moves into `RUMPSATA` (whole-archive) and `RUMPEXTRA`
  is removed.
- hurd.postinst: fixes old `sd*`/`ld*` nodes that name the kernel device directly
  (nodes with an `@` master, e.g. `@/dev/rumpusbdisk:`, are left alone) and creates
  `ld0`..`ld0s4`.

## Before sending

- The Hurd patches are based on Debian's `v0.9.git20261028` snapshot plus its
  `git-rumpdisk-countof` and `git-nvme` cherry-picks (savannah was unreachable).
  Rebase them onto savannah master and re-run `git format-patch` first.
- Debian rumpkernel version in the changelog is `0~20250111-11` (UNRELEASED); the
  hurd packaging build-depends on it.
- `ata-scsipi-dedup`: users of `librumpdev_ata` now also need `librumpdev_scsipi`.
  A dynamically linked rumpdisk from an older hurd may then lose ATAPI; the
  maintainer may want a `Breaks: hurd (<< …)`.
- The rump changes (virtio Makefiles, ppb, driver modules) are also NetBSD
  candidates; their `Forwarded:` fields say `no`.

## Known boot messages

- **Other virtio devices without a driver** (balloon, console, RNG, on real KVM hosts):
  each gets a `virtio_pci` transport and logs `virtioN: no matching child driver; not
  configured`, counted in `WARNING: N errors while detecting hardware`. Harmless;
  link order can't remove it because no child driver exists. Seen on the VPS (4 errors).
- **No hardware-detection warning:** rumpdisk links the virtio drivers before the
  virtio PCI transport (`rumpdev_virtio_vioscsi rumpdev_virtio_ld rumpdev_pci_virtio`).
  Module drivers initialize in link order; the other way round, virtio0 attached
  first, printed `no matching child driver; not configured`, and since 0004 boot
  showed `WARNING: N error(s) while detecting hardware`. Tested on 2026-11-30:
  virtio-scsi, virtio-blk and AHCI boots all reach login with neither line.
- **No `cd0` with virtio-scsi:** in virtio-scsi boots, QEMU's default q35 DVD never
  shows up (no `ahcisata0 port 2: device present`). This already happened on virtio8,
  so it isn't caused by 0004 or the link order. Not yet explained.
- **USB disks:** rumpusbdisk also names disks `sdN`; they keep their `/dev/udN`
  nodes (`@/dev/usbdisk:sdN`). See the cover letter.

## Tested (QEMU/KVM q35, UP gnumach)

- virtio-scsi behind a root port, root sd0s2, swap sd0s1: login 28 s, no
  `waiting for` line, dd 243 MB/s
- virtio-blk behind a root port, root ld0s2, swap ld0s1: login 26 s
- AHCI with a CD drive, root wd0s2: login 27 s, `cd0 at atapibus0`
- Upgrade from stock hurd -4: postinst switched sd nodes to `@/dev/disk:` and created ld0*
