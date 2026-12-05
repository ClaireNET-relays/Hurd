# hurd-relay: a Tor relay image for Debian GNU/Hurd

A ready-to-run Debian GNU/Hurd (amd64) disk image for running a **non-exit Tor
relay**, adding OS diversity to the Tor network. Write it to a VPS disk, drop
in one config file, and boot. On first boot it sets the hostname, network,
admin login and Tor, then deletes the config.

**Download:** [latest release](https://github.com/ali-raheem/ClaireNET-Hurd/releases/latest)
(the image is about 70 MB, plus the install scripts).

## Requirements

Stock GNU/Hurd has no virtio drivers, so the VPS must emulate older hardware
(images built with hurd-virtio's packages can also boot from virtio disks; see
"Root disk" below):

| | Needs | Notes |
|---|---|---|
| Hypervisor | KVM/QEMU | e.g. oVirt, Proxmox |
| NIC | **Intel e1000** | virtio-net: no network |
| Disk | **SATA (AHCI) or IDE** | virtio-scsi/virtio-blk: only with hurd-virtio's packages |
| Firmware | Legacy BIOS | |
| RAM / CPU | 1 GB / 1 vCPU; 2–4 GB for a busy relay | kernel is uniprocessor, so a 2nd vCPU stays idle |
| Disk | 4 GB minimum, 10–20 GB suggested | |
| Access | Rescue/live ISO + web console | for installing |

## Install

1. Download the image, its `.sha512`, `install-image.sh`, `preflight.sh`,
   `preflight-remote.sh` and `hurd-relay.conf.example` from the
   [latest release](https://github.com/ali-raheem/ClaireNET-Hurd/releases/latest)
   into one directory on a Linux machine. It needs xz, e2fsprogs (`debugfs`),
   util-linux (`sfdisk`) and ssh; no root. Then:

   ```sh
   sha512sum -c hurd-relay-amd64-*.img.xz.sha512
   chmod +x install-image.sh preflight.sh   # release downloads aren't executable
   ```
2. Boot the VPS from any Linux rescue/live ISO with SSH enabled. Check it and
   start your config: `./preflight.sh root@<rescue-ip> /dev/sda --config my-relay.conf`.
   It changes nothing on the VPS. It checks for BIOS (not UEFI), the disk
   controller (SATA/IDE; virtio-scsi or virtio-blk show as "needs" hurd-virtio's
   packages), an e1000 NIC (not virtio), RAM and the rescue tools. It then
   creates `my-relay.conf` from the example:
   - network settings filled in from the rescue system
   - your username and `~/.ssh/id_ed25519.pub` as the admin login

   Re-running it only updates the network lines.
3. Edit `my-relay.conf`: hostname, `TOR_NICKNAME`, `TOR_CONTACT`, bandwidth and
   family (see below).
4. Install, from your machine:

```sh
./install-image.sh hurd-relay-amd64-YYYYMMDD-YYYYMMDD.img.xz my-relay.conf root@<rescue-ip> /dev/sda
```

It checks your config and the image checksum, and writes the config into the
image locally. It then shows the target disk and asks you to type `yes`,
streams the image onto the disk and grows the root partition to fill it.
Detach the ISO and reboot. About a minute later, log in:
`ssh <ADMIN_USER>@<vps-ip>`.

**Other ways in:** `./install-image.sh IMAGE CONFIG --output configured.img`
just produces a configured raw image, which you can write however you like.
Without the script, from the rescue shell: `xz -dc IMAGE | dd of=/dev/sda bs=4M
conv=fsync`. Then grow partition 2 (`parted -s /dev/sda resizepart 2 100%;
e2fsck -f /dev/sda2; resize2fs /dev/sda2`), mount `/dev/sda2`, and save your
config there as `/hurd-relay.conf`.

## Moving an existing relay

To move a relay to Hurd and keep its fingerprint, history and flags, bring its
Tor keys and state along:

1. **Copy the old relay's data.** On the old system, stop Tor and copy its
   DataDirectory to your machine: `keys/` and `state`. That's usually
   `/var/lib/tor` on Linux and `/var/db/tor` on NetBSD/FreeBSD; check its
   torrc. Keep the copy private: it's the relay's identity.
2. **Put your old torrc settings in the config:** nickname, contact,
   bandwidth and family go in the matching config lines, anything else in
   `TOR_EXTRA_CONFIG`. First boot writes a new torrc, so a copied one would
   be overwritten. The family key goes in `TOR_FAMILY_KEY_B64`
   (`base64 -w0 old-tor/keys/NAME.secret_family_key`), with `TOR_FAMILY_ID` from
   the old torrc. It isn't copied from the data folder: `install-image.sh` stops
   if the old relay has a family key that the config doesn't match.
3. **Install with `--tor-data`:**

   ```sh
   ./install-image.sh --tor-data old-tor/ IMAGE.img.xz my-relay.conf root@<rescue-ip> /dev/sda
   ```

   It shows the relay fingerprint it's restoring, so you can check it's the
   right one. It warns if there are no ed25519 keys: Tor would then make a new
   ed25519 identity, which the directory authorities may reject. The files go in
   `/hurd-relay-tor` in the image. First boot moves them into `/var/lib/tor`
   with the right owner and shreds the copy.

**Never run the old and new relays at the same time.** If the new relay is on
the same VPS, the install wipes the old system, so copy the data off first.

Only the identity and onion keys and `state` are restored. The family key comes
from the config, and caches are downloaded again. **Offline master keys:** copy
the signing key and certificate as usual, and renew them on the new system.

**Without the script:** copy the files to `/hurd-relay-tor/keys/` (and
`/hurd-relay-tor/state`) on partition 2 from the rescue system, with any owner,
then reboot. This also works on a relay that's already running: any keys it
replaces are kept in `/var/lib/tor/keys.replaced-DATE`.

## Configuration

Everything is in `/hurd-relay.conf` (see `hurd-relay.conf.example`):

- **System:** `HOSTNAME`; `NET=dhcp`, or `static` with `ADDRESS` (CIDR), `GATEWAY` and `DNS`
- **Admin (required):** `ADMIN_USER`, `ADMIN_SSH_KEY`, optional `ADMIN_PASSWORD_HASH`
- **Tor:**
  - Required: `TOR_NICKNAME`, `TOR_CONTACT`
  - Bandwidth: `TOR_RATE`/`TOR_BURST` (default 256/512 KBytes), optional `TOR_ACCOUNTING_MAX`
  - Family (optional): `TOR_FAMILY_ID` + `TOR_FAMILY_KEY_B64` + `TOR_MY_FAMILY`
  - Any other torrc lines: `TOR_EXTRA_CONFIG`

If the config has an error, nothing is applied and the reason is in
`/var/log/hurd-relay-firstboot.log`. To fix it, mount the disk from rescue again,
correct `/hurd-relay.conf` and reboot. To change settings later, write a new
`/hurd-relay.conf` and reboot. SSH host keys and the relay identity are kept.

## Check it's working

```sh
sudo tail -f /var/log/tor/notices.log   # Bootstrapped 100%, ORPort reachable, self-test done
sudo cat /var/lib/tor/fingerprint
nyx -s /run/tor/control                 # the admin user is in the debian-tor group
sudo hurd-relay-audit <public-ip>       # open TCP ports: expect 22 and 9001
```

Within a few hours the relay shows on
[Relay Search](https://metrics.torproject.org/rs.html) with the platform "on GNU".

## Security model

- **No secrets in the image.** It ships with no SSH host keys and no Tor keys,
  and no account has a password. Root is locked and the Debian `demo` user is
  removed. Host keys are generated on first boot.
- **Locked until configured.** Booted without a config, nobody can log in.
- **SSH:** key-only, no root login. OpenSSH's `PerSourcePenalties` replaces
  fail2ban and blocklistd.
- **The config is shredded** after it's applied, because it may contain your
  family secret key.
- **No packet filter on Hurd.** There's no iptables, pf or npf. With Tor
  running, only TCP 22 and the ORPort listen. Use your provider's firewall for
  default-deny if it has one.

## Good to know

- **Clock:** there's no NTP daemon for hurd-amd64. `ntpdate` steps the clock at
  boot and every 30 minutes (`/etc/cron.d/hurd-relay-ntpdate`).
- **Updates are automatic** (`AUTO_UPGRADE=weekly`, the default). Once a
  week, at a random time chosen on first boot, `hurd-relay-upgrade` runs
  `apt-get upgrade --with-new-pkgs`. That never removes a package, so a broken
  Debian **sid** transition can't uninstall Tor. Debian's packages restart Tor
  and sshd when they're upgraded. On top of that, the script:
  - restarts Tor and sshd when any library changes
  - reboots when the kernel, the Hurd servers or libc change

  After upgrading it runs `apt-get autoremove --purge` to clear libraries that
  nothing needs any more. The packages the relay relies on are marked as
  manually installed, so autoremove can't touch them.

  Tested: a system 8 months behind sid upgraded 347 packages, rebooted into
  the new kernel and came back with Tor running. Log:
  `/var/log/hurd-relay-upgrade.log`. Run it by hand any time:
  `sudo hurd-relay-upgrade`.
- **Watchdog:** every 5 minutes `hurd-relay-watchdog` starts Tor or sshd if
  either has died. It also clears the apt cache if the disk passes 90%. If
  pfinet, the TCP/IP server, loses its IPv4 address, it reboots. That happens
  when pfinet dies: the Hurd restarts it without the address it had, Tor is
  killed (SIGLOST) and sshd stops answering. It doesn't reboot in the first
  10 minutes after boot, or more than once an hour. It also checks that sshd
  answers on 127.0.0.1:22, but only logs a failure, with timings for that
  port, the public address's port 22 and 127.0.0.1:9001. On a busy relay
  that check failed every 1-2 hours while sshd was working, and rebooting
  on it caused an outage.
- **Logs rotate** with logrotate (daily cron). The rules cover Tor (daily, keep
  5, Tor reopens its log), syslog, and the hurd-relay logs (monthly, keep 6).
- **Minimal install.** No man pages, docs (copyright files are kept) or
  translations; dpkg is configured not to install them
  (`/etc/dpkg/dpkg.cfg.d/90hurd-relay-nodoc`). apt doesn't install Recommends
  (`/etc/apt/apt.conf.d/90hurd-relay`). No gdb, compilers or full Perl
  (`perl-base` is there). Install what you need with apt.
- **Root disk: SATA/IDE, virtio-scsi or virtio-blk.** Hurd names a SATA/IDE
  disk `wd0`, a virtio-scsi disk `sd0` and a virtio-blk disk `ld0`. Virtio
  disks, and disks behind a PCI bridge such as a q35 root port, need an image
  built with [hurd-virtio](../../virtio/)'s
  packages: see the `rumpdisk:` line in `/etc/hurd-relay-release`.
  `install-image.sh` sets the name from preflight (`ROOT_DISK=sd0` or `ld0`
  with `--output`), and the same image boots from any of them:
  - GRUB reads the name from `grubenv`, and uses `wd0` if that virtio
    controller isn't there.
  - An early boot script makes fstab match the disk the system actually
    booted from.

  So moving the disk from virtio to SATA just works. For a move to virtio,
  pick "hurd-relay: set the root disk" in the GRUB menu on the console once.
  Such images hold hurd-virtio's packages (`apt-mark showhold`): the weekly
  upgrade leaves them alone, and its log says when Debian has a newer
  version.
- **Updating held packages** (a new hurd-virtio release, or a new patched
  tor): copy the `.deb`s to the relay and run
  `sudo hurd-relay-install-debs DIR`. It pauses the watchdog and the weekly
  upgrade, stops tor, runs `dpkg -i` detached from your SSH session (log:
  `/var/log/hurd-relay-install.log`), re-holds the packages and reboots.
  Don't use a plain `dpkg -i` on a busy relay: on 2026-12-01 one hung the
  VPS halfway through unpacking `hurd`, and the lost SSH session left it
  half-installed. `--no-reboot` restarts tor instead, for packages that
  don't need a reboot (tor itself).
- **Watchdog and stats.** Every 5 minutes `hurd-relay-watchdog` restarts tor
  or sshd if they died, and reboots (at most once an hour, never in the first
  10 minutes) when pfinet loses its address, fails loopback connects with
  ENOBUFS for 15 minutes, or answers neither sshd nor tor on loopback for
  15 minutes. It logs to `/var/log/hurd-relay-watchdog.log`, and appends
  memory figures and tor's OR connection count to
  `/var/log/hurd-relay-stats.log`. A hang of the whole system stops it too;
  then only a reset from the provider's console helps (try Ctrl+Alt+D there
  first: gnumach's kernel debugger, `show all tasks`, can show what's stuck).
- **It's experimental.** One relay, ClaireIS, runs on it in production (see
  the [top-level README](../README.md#status)). Stock pfinet fails with
  ENOBUFS above about 4,850 OR connections (its route cache holds 4,096
  entries); hurd-virtio's packages fix that from virtio10 on. With 896 MB of RAM
  the busy relay hung twice; 4 GB has been fine so far. Please report how
  it goes.

## Building the image

```sh
./build-image.sh                 # known-good Debian base (pinned), downloaded if missing
./build-image.sh --latest        # newest Debian Hurd image instead
./build-image.sh FILE.img.tar.xz # a base image you already have
./test-image.sh out/hurd-relay-amd64-*.img.xz   # boots it with a test config
TOR_DATA=dir ./test-image.sh ...                # also restores a relay identity and checks it
TEST_DISK=virtio-scsi ./test-image.sh ...       # boots from virtio-scsi behind a root port (sd0)
TEST_DISK=virtio-blk ./test-image.sh ...        # boots from virtio-blk behind a root port (ld0)
tests/run-abcd.sh out/...img.xz                 # the four disk layouts A-D, one boot each, serial logs
tests/run-upgrade.sh OLD.img.xz DEBS_DIR        # in-place upgrade of an older image with hurd-relay-install-debs
tests/deploy.sh USER@HOST DEBS_DIR              # the same on a live relay, then waits and checks it
```

Before updating a live relay's held packages, run `tests/run-abcd.sh` on an
image built with them and `tests/run-upgrade.sh` from the image the relay
runs now. Test logs go to `work/tests/`. When only `tor` changes, deploy
with `tests/deploy.sh --no-reboot`: it restarts Tor instead of the system.

**accept() resets:** `upstream/` has the reproducers for the pfinet `accept()`
bug. The reset must come from outside the guest: pfinet ignores
`SO_LINGER {1,0}` on loopback. With the test VM running, forward the ports
through its QEMU monitor (`echo 'hostfwd_add n0 tcp:127.0.0.1:9002-:9002' |
nc -q1 -U work/test-monitor.sock`), then:
- in the guest, `perl acceptsrv.pl 9002 nb 25` (non-blocking, like Tor) or
  `perl acceptsrv.pl 9002 blk 40 15` (blocking; waits 15 s so the
  connections queue first);
- on the host, `python3 upstream/rstclients.py 9002 20` (add `0.3` as a third
  argument for the blocking test).

Stock pfinet gives ENOTCONN (errno 1073741881); virtio11 gives ECONNABORTED
(1073741877). For Tor itself, forward 9001 and run `rstclients.py 9001 50`
against an unpatched Tor: on stock pfinet it logs `accept() failed: Transport
endpoint is not connected. Closing listener.` `accept4srv.c` is the same test
in C, for a guest with gcc.

No root needed. `build-image.sh` downloads Debian's prebuilt image into
`../images/` and verifies it. The pinned default is checked against a SHA-512
in the script, and any other base against Debian's SHA512SUMS. It installs
tor, nyx, ntpdate, sudo and cron plus the files in `overlay/` (via
`provision.sh` in a QEMU VM), and trims everything else (the `KEEP` list in
`provision.sh`). It then scrubs all per-machine state, checks the scrub, and
copies only the filesystem's used blocks (`e2image -ra`) so deleted data
doesn't bloat the compressed image.

**New Debian release:** run `--latest`, then `test-image.sh` on the result. If it
passes, update `PINNED_NAME` and `PINNED_SHA512` at the top of `build-image.sh`.

**Our Tor build:** `./build-tor-deb.sh 0.4.9.18` downloads that Tor release
and verifies it against Tor's release signing keys. It then builds it as a
hurd-amd64 `.deb`, using Debian's packaging plus the Hurd fixes in
`tor-patches/`, in a throwaway VM. Debian's tor lacks those fixes, and so
does upstream Tor as of 0.4.9.18:
- `hurd-accept-enotconn.patch`: stock Hurd's pfinet returns `ENOTCONN` from
  `accept()` for a connection reset before it was accepted, which made Tor
  close its ORPort for 30-40 s each time. (hurd-virtio's virtio11 pfinet
  returns ECONNABORTED instead; the patch is harmless there.)
- `hurd-control-unix-reuseaddr.patch`: Tor sets `SO_REUSEADDR` on accepted
  ControlSocket (AF_UNIX) connections, which Hurd refuses with ENOPROTOOPT,
  so the ControlSocket didn't work.

The version is `0.4.9.18-1+hurdrelay1`: above Debian's first upload of the same
release. To rebuild the same release with changed patches, raise the suffix
with `TOR_DEBVER=0.4.9.18-1+hurdrelay2`. The image holds `tor` and `tor-geoipdb`, so the weekly upgrade won't
swap in Debian's build without the fixes; it logs when Debian has a newer one
(`apt-mark unhold tor tor-geoipdb` once Debian's has the fixes). Then `DEBS=out/debs ./build-image.sh` builds the image with it.

**Virtio disks:** put hurd-virtio's release `.deb`s for `hurd`, `hurd-libs0.3`
and the rump runtime libraries (`librump0`, `librumpdev-disk0`, `-if0`,
`-pci0`, `-usb0`, `librumpnet0`) in the same `DEBS` directory. The build holds
them and records what rumpdisk supports in `/etc/hurd-relay-release`. Local
`.deb`s replace Debian's even when Debian's version sorts higher (Debian's
`hurd 1:0.9.git20261028-5` is above `-5~virtio11`), so check that the
hurd-virtio release isn't missing a Debian fix you need.

**Publishing:** make a GitHub release tagged with the build date, with the
image, its `.sha512` and the four install files:

```sh
gh release create vYYYYMMDD --title "hurd-relay image YYYY-MM-DD" --notes-file NOTES.md \
  out/<image>.img.xz out/<image>.img.xz.sha512 \
  install-image.sh preflight.sh preflight-remote.sh overlay/hurd-relay.conf.example
```
