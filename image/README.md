# image: the relay image

Scripts and files for building, testing and installing the relay image. The
build and install steps are in the [top-level README](../README.md); this page
is the reference for configuring and running a relay.

| File | What |
|---|---|
| `build-tor-deb.sh` | Builds our Tor `.deb`s (step 5) |
| `build-image.sh`, `provision.sh` | Build the image (step 6) |
| `test-image.sh` | Boots an image with a test config and checks it (step 7) |
| `preflight.sh`, `preflight-remote.sh` | Check a VPS from its rescue system (step 8) |
| `install-image.sh` | Writes the image and config to the VPS disk (step 8) |
| `overlay/` | Files installed into the image: first-boot configurator, watchdog, upgrade and install tools |
| `overlay/hurd-relay.conf.example` | Every config option, with comments |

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
   ./install-image.sh --tor-data old-tor/ out/hurd-relay-amd64-*.img.xz my-relay.conf root@<rescue-ip> /dev/sda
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

## Security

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

## Operation

- **Updates:** once a week (`AUTO_UPGRADE=weekly`) `hurd-relay-upgrade` runs
  `apt-get upgrade --with-new-pkgs`, which never removes packages. It restarts
  Tor and sshd when a library changes and reboots when the kernel, the Hurd
  servers or libc change. Log: `/var/log/hurd-relay-upgrade.log`. Run it by
  hand with `sudo hurd-relay-upgrade`.
- **Held packages:** the patched hurd, rump and tor packages are held, so the
  weekly upgrade leaves them alone and logs when Debian has a newer version.
  To install new builds, copy the `.deb`s to the relay and run
  `sudo hurd-relay-install-debs DIR`. It stops Tor, runs `dpkg -i` detached
  from your SSH session, holds the packages again and reboots
  (`--no-reboot` restarts Tor instead, for a Tor-only update).
- **Watchdog:** every 5 minutes `hurd-relay-watchdog` restarts Tor or sshd if
  they died, and reboots (at most once an hour, never in the first 10 minutes)
  when pfinet loses its address, fails loopback connects with ENOBUFS for
  15 minutes, or answers neither sshd nor Tor on loopback for 15 minutes.
  Logs: `/var/log/hurd-relay-watchdog.log` and `/var/log/hurd-relay-stats.log`.
  If the whole system hangs, reset it from the provider's console
  (Ctrl+Alt+D there first opens gnumach's kernel debugger).
- **Root disk:** a SATA/IDE disk is `wd0`, virtio-scsi `sd0`, virtio-blk
  `ld0`. `install-image.sh` sets the name from preflight. GRUB falls back to
  `wd0` if that controller isn't there, and an early boot script makes
  `/etc/fstab` match the disk the system booted from. After moving the disk to
  virtio, pick "hurd-relay: set the root disk" in the GRUB menu once.
- **Clock:** there's no NTP daemon on hurd-amd64; `ntpdate` steps the clock
  at boot and every 30 minutes.
- **Logs** rotate daily (Tor) or monthly (system and hurd-relay logs).
- **Minimal install:** no man pages, docs, translations, compilers or gdb.
  Install what you need with apt.
