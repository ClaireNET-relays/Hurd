# virtio: virtio-scsi and virtio-blk disks for GNU/Hurd

Disk support for Debian GNU/Hurd (hurd-amd64) on KVM hosts that only offer
virtio disks, using NetBSD's `vioscsi` and `ld_virtio` drivers in the rump
kernel that Hurd's `rumpdisk` runs.

| Path | What it is |
|---|---|
| [`upstream-patches/`](upstream-patches/) | The upstream-ready series: Debian `rumpkernel` packaging, Debian `hurd` packaging, and GNU Hurd (with cover letter). Start here |
| [`BUILDING.md`](BUILDING.md) | How to rebuild the `~virtio11` packages and a relay image from source, step by step |
| [`build/`](build/) | The build and test-image scripts used for the releases, and the local `~virtio11` packaging patch |
| [`patches/`](patches/) | Superseded. The earlier working patches to Debian's `rumpkernel` and `hurd` packages, as used for the first `~virtioN` builds |
| [`results/`](results/) | Test results: the first working virtio-scsi boot (virtio5) and the full virtio-scsi/virtio-blk/AHCI matrix (virtio10) |
| [`build-machine/`](build-machine/) | Scripts for a KVM-backed Hurd build VM (WSL2 or native Linux) |

Build order: `rumpkernel` first (install its `.deb`s), then `hurd`. See
[BUILDING.md](BUILDING.md) for the exact commands.

## Status

- **virtio-scsi** (modern, 1af4:1048) and **virtio-blk** (1af4:1042) both boot
  to login on QEMU/KVM q35, including behind a PCIe root port, as does AHCI.
- **In production** on a q35 KVM VPS (AMD EPYC) since 2026-11-29, root disk
  on virtio-scsi, uniprocessor gnumach.
- **SMP:** works locally on Intel; on the AMD VPS it hangs after `sd0`
  attaches. Under investigation.
- virtio-net has no driver.
- Not sent upstream yet.
