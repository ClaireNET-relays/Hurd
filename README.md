# ClaireNET-relays/Hurd

Running a Tor relay on Debian GNU/Hurd (hurd-amd64), and the Hurd patches
that make it work on an ordinary KVM VPS.

| Path | What it is |
|---|---|
| [`tor/`](tor/) | The **hurd-relay** disk image: build, test, preflight and install scripts, first-boot configurator, watchdog, firewall notes, and our Tor patches for Hurd |
| [`virtio/`](virtio/) | **virtio-scsi and virtio-blk** disk support for Hurd's `rumpdisk`, through NetBSD's virtio drivers in the rump kernel: the working Debian package patches, the upstream-ready series, test results and build-VM scripts |
| [`pfinet/`](pfinet/) | Fixes to Hurd's TCP/IP server found by running the relay: a larger IPv4 route cache (ENOBUFS above about 4,850 connections) and `accept()` returning ECONNABORTED for a reset connection, with reproducers and bug-hurd drafts |

**Start here:** to deploy a relay, follow the steps in [`tor/`](tor/README.md#deploy-a-relay-step-by-step).

Each folder has its own README.

## History

**Releases** carry the relay image, its install scripts, our Tor `.deb`s and
the virtio `hurd`/rump `.deb`s:
[latest release](https://github.com/ClaireNET-relays/Hurd/releases/latest).

This repository was started on 2026-12-05 with a clean history; earlier work
was in two private repositories.
