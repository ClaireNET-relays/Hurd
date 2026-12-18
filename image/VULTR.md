# Booting Hurd on Vultr with legacy VirtIO

These notes come from a custom Debian GNU/Hurd installation using
ClaireNET's VirtIO work. It ran directly on Vultr's KVM hypervisor with
legacy BIOS, i440FX, one vCPU and 1 GiB of RAM. I used a separate boot
image, so this was not a test of the installer in this directory.

## Disk and NIC

* The virtio-blk disk (`1af4:1001`) appeared as `ld0`. I booted a RAM
  probe first and checked that it could read a sector and bring up the
  virtio-net NIC (`1af4:1000`) as `vioif0`.
* My root filesystem was on partition 2, so the Mach command line used
  `root=part:2:device:ld0`. Check the partition number for your layout.
  I also needed a passive translator for `/dev/ld0s2` so that `fsck`
  could open the root partition.
* In local testing the boot stalled when both devices shared IRQ 11.
  With separate IRQs it completed. Check the console if a local VM
  behaves differently from the VPS.

## Static IPv6

A static neighbour entry on the test peer hid a multicast problem.
After registering the [multicast groups](../README.md#ipv6-neighbour-discovery-on-vioif0)
in rumpnet, I cleared that entry and completed a fresh Tor link handshake
over IPv6.

Separately, a router advertisement could replace the static address.
On my system pfinet already served both socket families. I reapplied
the address and link-local gateway together, then checked the effective
settings. Substitute your own interface, prefix and gateway.

```sh
fsysopts /servers/socket/2 -i /dev/vioif0 -A 2001:db8::15/64 -G fe80::1
fsysopts /servers/socket/2
```

This installation used `/dev/vioif0` directly. The repository image
exposes it as `/dev/eth0`. I ran the address setup after `networking`
and before SSH. Adding an rcS symlink alone left SSH starting too early
until I regenerated the startpar dependencies.

After detaching the ISO and rebooting from disk, Tor passed both ORPort
self-tests. External Tor handshakes over IPv4 and IPv6 returned the same
relay fingerprint as before the migration.
