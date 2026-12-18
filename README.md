# Hurd Tor relay

Build a Debian GNU/Hurd (amd64) disk image that runs a non-exit Tor relay on
a KVM VPS, including VPSes whose disk is virtio-scsi or virtio-blk.

The image is built from three sets of patched packages:

| Package | Version | What the patches add |
|---|---|---|
| rumpkernel | `0~20250111-11~virtio9` | NetBSD's virtio-scsi and virtio-blk drivers, PCI-PCI bridges (devices behind a PCIe root port), driver attach order |
| hurd | `1:0.9.git20261028-5~virtio11` | rumpdisk uses those drivers (`sd0`, `ld0`); pfinet: larger IPv4 route cache, `accept()` returns ECONNABORTED for a reset connection |
| tor | `0.4.9.18-1+hurdrelay1` | Survives `accept()` errors on Hurd; working ControlSocket |

| Path | Contents |
|---|---|
| [`patches/`](patches/) | The patches for each package |
| [`build/`](build/) | Host setup, the Hurd build VM, and the rumpkernel and hurd builds |
| [`image/`](image/) | Tor build, image build, test, preflight and install scripts, and the files installed into the image ([`image/README.md`](image/README.md): configuration and operation) |

## What you need

**To build:** Linux with KVM (`/dev/kvm`), or Windows with WSL2. About 30 GB
of free disk. The rumpkernel, hurd and Tor builds take a few hours in total.

**To run the relay:** a KVM VPS with

- legacy BIOS (not UEFI);
- an **Intel e1000** network card (virtio-net is
  [experimental](#virtio-net-experimental));
- a SATA, IDE, virtio-scsi or virtio-blk disk of 4 GB or more;
- 1 vCPU (the kernel is uniprocessor) and 1 GB of RAM, or 2–4 GB for a busy relay;
- a Linux rescue system you can SSH into, and a web console.

## 1. Set up the build host

On **Windows**, first enable WSL2 with nested virtualization:

1. Copy [`build/wslconfig.example`](build/wslconfig.example) to
   `%UserProfile%\.wslconfig`.
2. In PowerShell: `wsl --install -d Debian` (if needed), then `wsl --shutdown`.
3. Open Debian and continue below. Keep everything in the Linux home
   directory (`~/...`), not under `/mnt/c`.

On Debian or Ubuntu (native or WSL2):

```sh
sudo apt-get install -y git
git clone https://github.com/ClaireNET-relays/Hurd.git
cd Hurd
sh build/setup-wsl-host.sh       # qemu, e2fsprogs, curl, xz, ssh, netcat-openbsd, gpg; /dev/kvm access
```

If it adds you to the `kvm` group, open a new shell before going on.
Steps 2–4 run from the top of the checkout, steps 5–8 from `image/`.

## 2. Create the build VM (once)

```sh
sh build/build-vm.sh create
```

This downloads Debian's GNU/Hurd base image
`debian-hurd-amd64-20260314.img.tar.xz`, checks its SHA-512, grows it to
15 GB, boots it and installs the build dependencies. Its files live in
`~/hurd-build` (set `WORK` to change that). `sh build/build-vm.sh ssh` logs in.

## 3. Build rumpkernel

```sh
sh build/build-rumpkernel.sh
```

It clones Debian's rumpkernel packaging
(`https://salsa.debian.org/hurd-team/rumpkernel.git`, commit `c58606796`),
applies [`patches/rumpkernel/0001`–`0005`](patches/rumpkernel/), sets the
version to `0~20250111-11~virtio9` and builds it in the VM.

Success ends with `RUMP9-OK`. The packages are in `~/hurd-build/debs/virtio9/`,
for example `librumpdev-disk0_0~20250111-11~virtio9_hurd-amd64.deb`.

## 4. Build hurd

```sh
sh build/build-hurd.sh
```

It clones Debian's hurd packaging
(`https://salsa.debian.org/hurd-team/hurd.git`, commit `dee55e8f4`), applies
[`patches/hurd/0001`](patches/hurd/) (virtio in rumpdisk) and
[`0002`](patches/hurd/) (the two pfinet fixes and version
`1:0.9.git20261028-5~virtio11`), installs the step 3 packages in the VM and
builds it. It then checks that both pfinet fixes are in the binary.

Success ends with `HURD11-OK`. The packages are in `~/hurd-build/debs/virtio11/`,
for example `hurd_0.9.git20261028-5~virtio11_hurd-amd64.deb`.

## 5. Build Tor

```sh
cd image
./build-tor-deb.sh 0.4.9.18
```

It downloads Tor 0.4.9.18, checks its SHA-256 and the Tor release signature,
and builds it with Debian's packaging plus [`patches/tor/`](patches/tor/) in
a throwaway VM. The packages are in `image/out/debs/`:
`tor_0.4.9.18-1+hurdrelay1_hurd-amd64.deb` and
`tor-geoipdb_0.4.9.18-1+hurdrelay1_all.deb`.

## 6. Build the image

Put exactly these ten runtime packages in `image/out/debs/` (the two Tor
packages are already there):

```sh
cp ~/hurd-build/debs/virtio11/hurd_*~virtio11_hurd-amd64.deb \
   ~/hurd-build/debs/virtio11/hurd-libs0.3_*~virtio11_hurd-amd64.deb out/debs/
for p in librump0 librumpdev-disk0 librumpdev-if0 librumpdev-pci0 librumpdev-usb0 librumpnet0; do
  cp ~/hurd-build/debs/virtio9/${p}_0~20250111-11~virtio9_hurd-amd64.deb out/debs/
done
ls out/debs      # 10 .debs, plus Tor's SHA256SUMS
DEBS=out/debs ./build-image.sh
```

Don't add the `-dev`, `-doc` or `-prof` packages or the `.udeb`s: every
package in `DEBS` is installed into the image.

The script boots the base image in a VM, installs Tor and the packages from
`DEBS`, holds them, installs the files from [`image/overlay/`](image/overlay/),
trims the system, removes all keys and machine state, and compresses the result
to `image/out/hurd-relay-amd64-20260314-<date>.img.xz` (about 70 MB) with a
`.sha512`. Near the end it prints the `rumpdisk:` line (virtio-scsi,
virtio-blk, PCI bridges) and the held packages.

## 7. Test the image

```sh
./test-image.sh out/hurd-relay-amd64-*.img.xz                         # SATA disk
TEST_DISK=virtio-scsi ./test-image.sh out/hurd-relay-amd64-*.img.xz   # virtio-scsi behind a root port
TEST_DISK=virtio-blk  ./test-image.sh out/hurd-relay-amd64-*.img.xz   # virtio-blk behind a root port
```

Each run boots the image with a throwaway config, checks the system, and
waits for Tor to bootstrap. It ends with `RESULT: all checks ok` (exit 0) or
`RESULT: N check(s) failed` (exit 1). The test relay never publishes itself.

## 8. Install on the VPS

1. Boot the VPS into its Linux rescue system with SSH enabled.
2. Check it and create a starter config (changes nothing on the VPS):
   ```sh
   ./preflight.sh root@<rescue-ip> /dev/sda --config my-relay.conf
   ```
   It checks for BIOS, the disk controller, an e1000 NIC, RAM and the rescue
   tools, and fills in the network settings and your SSH key.
3. Edit `my-relay.conf`: at least `HOSTNAME`, `TOR_NICKNAME` and
   `TOR_CONTACT`; bandwidth and family as needed (all options:
   [`image/README.md`](image/README.md#configuration)).
4. Write the image (asks you to type `yes` first):
   ```sh
   ./install-image.sh out/hurd-relay-amd64-*.img.xz my-relay.conf root@<rescue-ip> /dev/sda
   ```
   To move an existing relay and keep its identity, add `--tor-data DIR`
   ([details](image/README.md#moving-an-existing-relay)).
5. Detach the rescue ISO and reboot. About a minute later:
   `ssh <ADMIN_USER>@<vps-ip>`.

## 9. Check the relay

```sh
sudo tail -f /var/log/tor/notices.log   # Bootstrapped 100%, ORPort reachable, self-test done
sudo cat /var/lib/tor/fingerprint
nyx -s /run/tor/control
sudo hurd-relay-audit <public-ip>       # listening TCP ports: expect 22 and 9001
```

Within a few hours the relay appears on
[Relay Search](https://metrics.torproject.org/rs.html) with the platform "on GNU".

## virtio-net (experimental)

Use this if your VPS offers only virtio-net. Keep the web console at hand.
The [Vultr boot notes](image/VULTR.md) describe a separate installation
with the same drivers. The image's automatic NIC setup is still experimental.

1. In steps 3 and 4, build with `VIOIF=1`. This adds
   [`patches/rumpkernel/0006`](patches/rumpkernel/),
   [`patches/hurd/0003`](patches/hurd/) (NetBSD's `vioif` driver in
   `/hurd/rumpnet`) and [`0004`](patches/hurd/) (opt-in IPv6 multicast):
   ```sh
   VIOIF=1 sh build/build-rumpkernel.sh   # ends with RUMP9-OK
   VIOIF=1 sh build/build-hurd.sh         # ends with HURD11-OK
   ```
   The rumpkernel packages stay in `~/hurd-build/debs/vioif1/`.
   The new hurd packages go in `~/hurd-build/debs/vioif2/`.
2. In step 6, use these eight packages instead, and remove any `~virtio11` or
   `~virtio9` ones already in `out/debs/` (every package there is installed):
   ```sh
   rm -f out/debs/hurd*_hurd-amd64.deb out/debs/librump*_hurd-amd64.deb
   V=~/hurd-build/debs/vioif1
   H=~/hurd-build/debs/vioif2
   cp $H/hurd_*_hurd-amd64.deb $H/hurd-libs0.3_*_hurd-amd64.deb out/debs/
   for p in librump0 librumpdev-disk0 librumpdev-if0 librumpdev-pci0 librumpdev-usb0 librumpnet0; do
     cp $V/${p}_0~20250111-11~virtio9+vioif1_hurd-amd64.deb out/debs/
   done
   ls out/debs      # these 8, the 2 Tor .debs and SHA256SUMS
   DEBS=out/debs ./build-image.sh
   ```
   `build-image.sh` then prints
   `rumpnet: e1000 (wm), virtio-net (vioif, experimental)`.
3. In step 7, also run
   `TEST_NIC=virtio-net ./test-image.sh out/hurd-relay-amd64-*.img.xz`.
4. In step 8, `preflight.sh` shows the NIC as "needs" and
   `network under Hurd: vioif0`. `install-image.sh` refuses an image without
   the driver. At boot, `hurd-relay-nic` points `/dev/eth0` at `vioif0`
   (log: `/var/log/hurd-relay-nic.log`).

### IPv6 neighbour discovery on vioif0

If IPv6 works only with a static neighbour entry on the peer, check
whether neighbour solicitations reach pfinet. The rump kernel drives the
NIC but pfinet owns the addresses. To register the multicast groups for
one static address, pass the address without a prefix length when starting
the translator. For example, on a fresh system before attaching the NIC:

```sh
settrans -c /dev/rumpnet /usr/bin/env RUMPNET_IPV6=2001:db8::15 /hurd/rumpnet
```

Replace the example address with the one you configure in pfinet.
On first open, rumpnet asks `vioif0` to receive the all-nodes group and
the solicited-node groups for that address and the MAC-derived link-local
address. It logs registration failures and leaves IPv4 available.
With the variable unset the driver behaves as before.

This does not configure pfinet, routes or Tor. Changing the address
requires restarting the translator. Test from a peer on the same link
with the neighbour entry cleared, then check a fresh IPv6 connection.

## Limitations

- Legacy BIOS only.
- One vCPU.
- e1000 network card; virtio-net is [experimental](#virtio-net-experimental).
- No packet filter on Hurd: set default-deny at your provider's firewall,
  allowing TCP 22 and your ORPort in.
- The image configures IPv4 only.
