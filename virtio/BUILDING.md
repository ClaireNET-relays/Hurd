# Building the virtio11 packages and a relay image from source

This page rebuilds the `~virtio11` release from this repository alone:

1. **rumpkernel `0~20250111-11~virtio9`**: the NetBSD virtio-scsi and
   virtio-blk drivers, PCI-PCI bridges, and the driver-module ordering fix.
2. **hurd `1:0.9.git20261028-5~virtio11`**: rumpdisk with those drivers, plus
   the two pfinet fixes (the IPv4 route cache, and accept() ECONNABORTED).
3. **A relay image** with these packages and our Tor, built by
   [`tor/hurd-relay-image/build-image.sh`](../tor/hurd-relay-image/build-image.sh).

Steps 1 and 2 run in a Debian GNU/Hurd build VM under KVM. On its single
vCPU, the hurd build alone takes about 25–40 minutes.

The release packages were built from exactly these source trees: the same
commits and the same patches, with the same package versions. Expect working
packages, not byte-identical files. The changelog trailers and the build
dates differ.

## What you need

- Linux with KVM (`/dev/kvm` readable and writable), or WSL2 with nested
  virtualization. On Windows, follow the WSL2 steps in
  [`tor/README.md`](../tor/README.md) step 2 first: `wslconfig.example`, then
  `setup-wsl-host.sh`.
- `qemu-system-x86`, `e2fsprogs`, `util-linux`, `git`, `curl`, `xz-utils`,
  `openssh-client`, `netcat-openbsd`, and `sudo` (`build-vm.sh create` grows
  the build VM's disk through a loop device).
- About 30 GB free, and a checkout of this repository on the Linux
  filesystem (`~/...`, not `/mnt/c`).

All the scripts keep their state in `WORK` (default `~/hurd-virtio`).

```sh
git clone https://github.com/ClaireNET-relays/Hurd.git
cd Hurd/virtio
```

## 1. The build VM (once)

```sh
sh build-machine/build-vm.sh create
```

This command:
- downloads the pinned base image `debian-hurd-amd64-20260314.img.tar.xz`
  and checks its SHA-512;
- grows the image to 15 GB and adds a fresh SSH key (`$WORK/buildvm_key`);
- boots the VM and installs the build dependencies for `hurd` and `rumpkernel`.

The result is `$WORK/buildvm.img`. Later steps start the VM themselves. To get
a shell in it, run `sh build-machine/build-vm.sh ssh`.

If Debian has rotated the base image out of `latest/`, copy
`debian-hurd-amd64-20260314.img.tar.xz` into `$WORK/images/` by hand. The
SHA-512 check still applies.

## 2. rumpkernel `0~20250111-11~virtio9`

| Source | Commit / patches |
|---|---|
| `https://salsa.debian.org/hurd-team/rumpkernel.git` | `c58606796` ("fix modifying debian conf files") |
| this repository | [`upstream-patches/rumpkernel-debian/0001`–`0005`](upstream-patches/rumpkernel-debian/), with `git am` |
| local version | `debian/changelog` top entry `0~20250111-11` → `0~20250111-11~virtio9` |

```sh
sh build/run-build-rumpkernel.sh
```

Doing the same by hand:

```sh
git clone https://salsa.debian.org/hurd-team/rumpkernel.git ~/hurd-virtio/rumpkernel-virtio9
cd ~/hurd-virtio/rumpkernel-virtio9
git checkout -b virtio9 c58606796
git am /path/to/Hurd/virtio/upstream-patches/rumpkernel-debian/000[1-5]-*.patch
sed -i '1s/^rumpkernel (0~20250111-11)/rumpkernel (0~20250111-11~virtio9)/' debian/changelog
git commit -am "Local version 0~20250111-11~virtio9"
# copy the tree (without .git) to /root/v9/rumpkernel in the VM, then in the VM:
cd /root/v9/rumpkernel && DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc
```

The build prints `RUMP-BUILD-OK`. `$WORK/debs/virtio9/` then has 16 `.deb`s
and 8 `.udeb`s, all named `*_0~20250111-11~virtio9_hurd-amd64.*`:

```
librump0  librump-dev  librumpdev-audio0  librumpdev-audio-dev
librumpdev-disk0  librumpdev-disk-dev  librumpdev-if0  librumpdev-if-dev
librumpdev-pci0  librumpdev-pci-dev  librumpdev-usb0  librumpdev-usb-dev
librumpfs0  librumpfs-dev  librumpnet0  librumpnet-dev
```

There's also a `-udeb` for each runtime library, plus
`rumpkernel_0~20250111-11~virtio9_hurd-amd64.{buildinfo,changes}`.

## 3. hurd `1:0.9.git20261028-5~virtio11`

| Source | Commit / patches |
|---|---|
| `https://salsa.debian.org/hurd-team/hurd.git` | `dee55e8f4` ("fix upstream patch to debian path") |
| this repository | [`upstream-patches/hurd-debian/0001`](upstream-patches/hurd-debian/): virtio-scsi and virtio-blk in rumpdisk, MAKEDEV `sd`/`ld`, the postinst node fixes, and the rumpkernel build-dependency |
| this repository | [`build/hurd-debian-0002-virtio11-pfinet-patches-and-version.patch`](build/hurd-debian-0002-virtio11-pfinet-patches-and-version.patch): adds the two pfinet quilt patches and the `~virtio11` changelog entry |

Patch 0002 adds the pfinet patches as `debian/patches/pfinet-route-cache.diff`
and `debian/patches/pfinet-accept-econnaborted.patch`. They are appended to
`debian/patches/series` after `git-makedev-sd-ld`. Their contents are
byte-identical to
[`pfinet/route-cache/debian-pfinet-route-cache.diff`](../pfinet/route-cache/debian-pfinet-route-cache.diff)
and
[`pfinet/accept/pfinet-accept-econnaborted.patch`](../pfinet/accept/pfinet-accept-econnaborted.patch).

```sh
sh build/run-build-hurd.sh
```

Doing the same by hand:

```sh
git clone https://salsa.debian.org/hurd-team/hurd.git ~/hurd-virtio/hurd-virtio11
cd ~/hurd-virtio/hurd-virtio11
git checkout -b virtio11 dee55e8f4
git am /path/to/Hurd/virtio/upstream-patches/hurd-debian/0001-*.patch \
       /path/to/Hurd/virtio/build/hurd-debian-0002-*.patch
# copy the tree (without .git) to /root/v11/hurd in the VM, and the
# librump*~virtio9 .debs to /root/v11; then in the VM:
apt-get install -y --allow-downgrades /root/v11/librump*~virtio9_*.deb
cd /root/v11/hurd && DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc -d
```

The build needs `-d` because the packaging build-depends on rumpkernel
`>= 0~20250111-11`, and the local `~virtio9` version sorts just below that.

[`build/hurd-build.sh`](build/hurd-build.sh) also checks that both pfinet
patches apply and reach the binary:
- `RT_HASH_DIVISOR` is 2048;
- `rt_hash_table` is `0x4000` bytes in `build-deb/pfinet/route.o` and `pfinet`;
- `inet_accept` compares the socket state with `TCP_CLOSE` (7) and loads
  `-ECONNABORTED` (`0xffffff99`).

It ends with `HURD-BUILD-OK`. `$WORK/debs/virtio11/` then has:

```
hurd_0.9.git20261028-5~virtio11_hurd-amd64.deb
hurd-dev_0.9.git20261028-5~virtio11_hurd-amd64.deb
hurd-doc_0.9.git20261028-5~virtio11_all.deb
hurd-libs0.3_0.9.git20261028-5~virtio11_hurd-amd64.deb
hurd-prof_0.9.git20261028-5~virtio11_hurd-amd64.deb
hurd-udeb_0.9.git20261028-5~virtio11_hurd-amd64.udeb
hurd-libs0.3-udeb_0.9.git20261028-5~virtio11_hurd-amd64.udeb
hurd_0.9.git20261028-5~virtio11_hurd-amd64.{buildinfo,changes}
inet_accept.dis          (the disassembly checked above)
```

The epoch `1:` is not part of the file names.

## 4. Boot-test images (optional)

```sh
sh build/mk-test.sh virtio11
```

The script:
- copies `buildvm.img` and installs the new `hurd`, `hurd-libs0.3` and
  `hurd-dev` into the copy;
- writes `$WORK/test11.img` (root `wd0`, SATA), `test11sd.img` (root `sd0`,
  virtio-scsi) and `test11ld.img` (root `ld0`, virtio-blk).

It boots the copy with [`build/testimg.sh`](build/testimg.sh), and switches
the root disk offline with [`build/setroot2.sh`](build/setroot2.sh).

Boot each image with [`tor/run-hurd.sh`](../tor/run-hurd.sh):

```sh
cd ../tor
IMG=~/hurd-virtio/test11sd.img MACHINE=q35 DISK=virtio-scsi SNAPSHOT=1 ./run-hurd.sh
IMG=~/hurd-virtio/test11ld.img MACHINE=q35 DISK=virtio-blk  SNAPSHOT=1 ./run-hurd.sh
IMG=~/hurd-virtio/test11.img   MACHINE=q35 DISK=ahci        SNAPSHOT=1 ./run-hurd.sh
```

What to look for in the serial log is in
[`results/virtio10.md`](results/virtio10.md):
- `vioscsi0`/`sd0` or `ld0` attach lines;
- no `no matching child driver`;
- no `error(s) while detecting hardware`;
- a `login:` prompt.

The pfinet tests are in [`../pfinet/`](../pfinet/).

## 5. The relay image

`build-image.sh` installs every `.deb` in `DEBS` over Debian's packages, so
`DEBS` must hold only the runtime packages: the two hurd packages, six rump
libraries, and our Tor. Don't add the `-dev`, `-doc` or `-prof` packages, the
`.udeb`s, `librumpfs0` or the audio libraries.

```sh
cd tor/hurd-relay-image                    # from the top of the repository
./build-tor-deb.sh 0.4.9.18                # our Tor, into out/debs
mkdir -p ~/relay-debs-virtio11
cp out/debs/tor_0.4.9.18-1+hurdrelay1_hurd-amd64.deb \
   out/debs/tor-geoipdb_0.4.9.18-1+hurdrelay1_all.deb ~/relay-debs-virtio11/
cp ~/hurd-virtio/debs/virtio11/hurd_0.9.git20261028-5~virtio11_hurd-amd64.deb \
   ~/hurd-virtio/debs/virtio11/hurd-libs0.3_0.9.git20261028-5~virtio11_hurd-amd64.deb \
   ~/relay-debs-virtio11/
for p in librump0 librumpdev-disk0 librumpdev-if0 librumpdev-pci0 librumpdev-usb0 librumpnet0; do
  cp ~/hurd-virtio/debs/virtio9/${p}_0~20250111-11~virtio9_hurd-amd64.deb ~/relay-debs-virtio11/
done
DEBS=~/relay-debs-virtio11 ./build-image.sh
./test-image.sh out/hurd-relay-amd64-*.img.xz
```

`~/relay-debs-virtio11` should hold these ten files, the same set the
2026-12-05 image was built from:

```
hurd_0.9.git20261028-5~virtio11_hurd-amd64.deb
hurd-libs0.3_0.9.git20261028-5~virtio11_hurd-amd64.deb
librump0_0~20250111-11~virtio9_hurd-amd64.deb
librumpdev-disk0_0~20250111-11~virtio9_hurd-amd64.deb
librumpdev-if0_0~20250111-11~virtio9_hurd-amd64.deb
librumpdev-pci0_0~20250111-11~virtio9_hurd-amd64.deb
librumpdev-usb0_0~20250111-11~virtio9_hurd-amd64.deb
librumpnet0_0~20250111-11~virtio9_hurd-amd64.deb
tor_0.4.9.18-1+hurdrelay1_hurd-amd64.deb
tor-geoipdb_0.4.9.18-1+hurdrelay1_all.deb
```

Near the end of its output, `build-image.sh` prints:
- `hurd 1:0.9.git20261028-5~virtio11: virtio-scsi, virtio-blk, PCI bridges`;
- `/dev/sd0s2` and `/dev/ld0s2` nodes that point at `@/dev/disk:`;
- a `held:` line listing the hurd, rump and tor packages.

It writes `out/hurd-relay-amd64-20260314-<build date>.img.xz` and its
`.sha512`. `TEST_DISK=virtio-scsi` or `TEST_DISK=virtio-blk ./test-image.sh ...`
boots the image from a virtio disk.

## Files in `build/`

| File | Runs on | What |
|---|---|---|
| `run-build-rumpkernel.sh` | host | Prepares the rumpkernel tree (§2), builds it in the VM and fetches the `.deb`s |
| `rump-build.sh` | build VM | `dpkg-buildpackage` for rumpkernel |
| `run-build-hurd.sh` | host | Prepares the hurd tree (§3), builds it in the VM and fetches the `.deb`s |
| `hurd-build.sh` | build VM | Installs the rump `.deb`s, checks the pfinet patches, then runs `dpkg-buildpackage` for hurd and checks the objects |
| `hurd-debian-0002-virtio11-pfinet-patches-and-version.patch` | | The local hurd packaging commit for `~virtio11` |
| `mk-test.sh`, `guest-install.sh` | host / test VM | Make the wd0/sd0/ld0 test images (§4) |
| `testimg.sh` | host | Boot an image writable on SATA with SSH (port 2231), run commands, halt it |
| `setroot2.sh` | host | Offline: switch an image's root and swap between `wd0`, `sd0` and `ld0` (grub.cfg and fstab, with debugfs) |
| `fsck.sh` | host | `e2fsck` the root partition of an image |
