# tor: deploy a Tor relay on Debian GNU/Hurd

Everything needed to run a non-exit Tor relay on Debian GNU/Hurd on a small
KVM VPS: the **hurd-relay** image maker, the installer, a first-boot
configurator, a watchdog, firewall notes and our Tor patches for Hurd. It
adds an OS that the Tor network barely has.

## Deploy a relay, step by step

1. **Check your VPS fits** ([What you need](#what-you-need) below): KVM, an
   e1000 NIC, a SATA/IDE disk (or virtio-scsi/virtio-blk with the
   [virtio](../virtio/) packages), legacy BIOS, and a Linux rescue system
   you can SSH into.
2. **Get an image.** Either download the latest image and install scripts
   from the [releases page](https://github.com/ClaireNET-relays/Hurd/releases/latest), or build one yourself on a Linux machine with KVM
   (no root needed). It needs qemu-system-x86, e2fsprogs, util-linux, curl,
   xz-utils, openssh-client and netcat-openbsd, and read/write access to
   `/dev/kvm`:
   ```sh
   cd tor/hurd-relay-image                 # from the top of the repository
   ./build-tor-deb.sh 0.4.9.18             # our Tor with the Hurd fixes, into out/debs
   DEBS=out/debs ./build-image.sh          # Debian's pinned Hurd base, our Tor and the overlay
   ./test-image.sh out/hurd-relay-amd64-*.img.xz   # boots it locally with a test config
   ```
   Build our Tor first: a plain `./build-image.sh` uses Debian's Tor, which on
   stock Hurd closes its ORPort whenever a client resets a connection before
   `accept()`. For the virtio disk drivers and the pfinet fixes too, put the
   `hurd`, `hurd-libs0.3` and rump runtime `.deb`s from the
   [latest release](https://github.com/ClaireNET-relays/Hurd/releases/latest)
   in `out/debs` before building, or build those packages from source with
   [`virtio/BUILDING.md`](../virtio/BUILDING.md). Details:
   [Building the image](hurd-relay-image/README.md#building-the-image).

   **On Windows**, build in WSL2 (Debian or Ubuntu) with nested
   virtualization: copy [`wslconfig.example`](../virtio/build-machine/wslconfig.example)
   to `%UserProfile%\.wslconfig`, run `wsl --shutdown`, then in WSL run
   [`setup-wsl-host.sh`](../virtio/build-machine/setup-wsl-host.sh) to install
   the packages and get `/dev/kvm` access. Clone the repository inside WSL
   (`~/...`), not under `/mnt/c`: it's much faster there, and a Windows
   checkout may have CRLF line endings that break the scripts.

   `test-image.sh` prints `ok`/`FAIL` for each check, ends with
   `RESULT: all checks ok` (exit 0) or `RESULT: N check(s) failed` (exit 1),
   and leaves the VM running. The test relay is
   never published (`PublishServerDescriptor 0`).
3. **Preflight the VPS.** Boot it into its rescue system, then from your
   machine: `./preflight.sh root@<rescue-ip> /dev/sda --config my-relay.conf`.
   It changes nothing, checks the hardware and writes a starter config.
4. **Fill in `my-relay.conf`**: hostname, `TOR_NICKNAME`, `TOR_CONTACT`,
   bandwidth and family ([Configuration](hurd-relay-image/README.md#configuration)).
   Moving an existing relay? Bring its keys along with `--tor-data`
   ([Moving an existing relay](hurd-relay-image/README.md#moving-an-existing-relay)).
5. **Install:** `./install-image.sh <image>.img.xz my-relay.conf root@<rescue-ip> /dev/sda`,
   type `yes`, detach the rescue ISO and reboot.
6. **Check it:** `ssh <admin>@<vps-ip>`, then follow
   [Check it's working](hurd-relay-image/README.md#check-its-working). Within
   a few hours the relay shows on Relay Search with the platform "on GNU".

The full guide, with the security model and day-to-day notes, is
[hurd-relay-image/README.md](hurd-relay-image/README.md).

## What you need

- A KVM VPS with an **Intel e1000 NIC** and a **SATA or IDE disk**. Stock
  Hurd has no virtio drivers; images built with
  [hurd-virtio](../virtio/)'s packages also
  boot from virtio-scsi and virtio-blk disks. virtio-net still has no driver.
- Legacy BIOS, 1 vCPU and 4 GB of disk or more. 1 GB of RAM boots and runs a
  quiet relay; for a busy relay (thousands of connections) give it 2–4 GB.
- A Linux rescue system you can SSH into, to write the image.

`preflight.sh` checks all of this from the rescue system before you install.

## Known limitations

- **Legacy BIOS only**, no UEFI.
- **One vCPU.** The image runs the uniprocessor kernel. SMP gnumach works
  locally on Intel but hung on an AMD EPYC VPS.
- **Network: e1000 only.** There is no virtio-net driver yet.
- **Disk:** SATA/IDE with stock Hurd, or virtio-scsi/virtio-blk with the
  [virtio](../virtio/) packages.
- **No packet filter.** Firewall the relay at your provider or from another
  host: see [`hurd-firewall/`](hurd-firewall/).
- **No IPv6 yet.** It kept raising issues in testing, so the relay is IPv4 only.
- **pfinet, not lwip.** lwip is faster but has use-after-free races under load.

## What's here

| Path | What it is |
|---|---|
| [`hurd-relay-image/`](hurd-relay-image/) | The image: build, test, preflight and install scripts, and the first-boot configurator (`overlay/`) |
| [`hurd-firewall/`](hurd-firewall/) | Hurd has no packet filter: the sshd hardening, rules for a provider-side firewall, and a listening-port audit script |
| [`torrc.hurd`](torrc.hurd) | Hand-written torrc for a Hurd relay (the image generates its own) |
| [`sample-configs/`](sample-configs/) | The NetBSD torrc and npf.conf the Hurd setup mirrors |
| `run-hurd.sh`, `hssh`, `test-boot.sh`, `sendkeys.py` | Local QEMU/KVM tools used to test Hurd: boot with different disk and NIC types, SSH in, type on the console |

## Status

The image is tested in QEMU/KVM: it boots, configures itself on first boot,
bootstraps Tor as a relay, upgrades itself and restarts Tor and sshd when
needed. It's still experimental: please report how it goes.

**In production:** ClaireIS (`1DFB4800…BFC0`) has run on GNU/Hurd since
2026-11-29, on a q35 KVM VPS (Hostkey) with its root disk on virtio-scsi
behind a PCIe root port and an e1000 NIC. What it has shown so far:

- **Tor closed its ORPort** whenever a client reset a connection before
  `accept()` (Hurd's pfinet returns ENOTCONN). Fixed by our Tor patch
  (`tor-patches/hurd-accept-enotconn.patch`); none since 2026-11-29.
  hurd-virtio's virtio11 also fixes pfinet itself: `accept()` returns
  ECONNABORTED, which stock Tor already ignores. Tested with Debian's
  unpatched Tor: on virtio11 a flood of resets left the ORPort open; on
  virtio10 the same flood closed it. The Tor patch stays, for stock Hurd.
- **ENOBUFS above about 4,850 connections:** pfinet's IPv4 route cache held
  only 4,096 entries, so `connect()` failed with ENOBUFS, loopback included,
  and the box later hung. Fixed in hurd-virtio's virtio10 (route cache
  32,768), and unchanged in virtio11. From 2026-12-01 21:14 to 2026-12-03
  on virtio10 and then virtio11: up to 4,976 OR connections, above 4,850
  for hours at a time, no ENOBUFS and no watchdog action.
- **Two full hangs** on the old 896 MB VM (2026-11-30 and 2026-12-01), both
  while pfinet was in its ENOBUFS state; the second during an in-place
  `dpkg -i` under load. The VM now has 2 vCPU / 4 GB, and held packages are
  updated with `hurd-relay-install-debs` (stops Tor, runs dpkg detached).
- **Now running** (since 2026-12-03): hurd-virtio virtio11 and our Tor
  `0.4.9.18-1+hurdrelay1`, which also fixes Tor's ControlSocket on Hurd
  (`tor-patches/hurd-control-unix-reuseaddr.patch`). Tor upgrades only
  restart Tor (`hurd-relay-install-debs --no-reboot`).
- Upstream: the pfinet patches are in [`../pfinet/`](../pfinet/), for
  bug-hurd, and the Tor patches are in `hurd-relay-image/tor-patches/`, for
  Tor. The `accept()` reproducers are in `hurd-relay-image/upstream/`.
