# pfinet: enlarge the IPv4 route cache (#6)

Separate from the virtio series; for bug-hurd@gnu.org on its own.

- `0001-pfinet-enlarge-the-IPv4-route-cache.patch`: `git am` form, against salsa
  `hurd-team/hurd` master (`dee55e8f4`). `RT_HASH_DIVISOR` 256 → 2048, and
  `rt_hash_code()` masks with `RT_HASH_DIVISOR-1`. gc_thresh becomes 2048 and
  max_size 32768 (was 4096); the average chain length at max_size stays 16.
- `debian-pfinet-route-cache.diff`: the same change as a quilt patch for
  `debian/patches/` (used in v0.4-virtio10).
- `rtfill.c`: load test. Opens N non-blocking connects to distinct unreachable
  addresses in 198.18.0.0/15 (each pins a route cache entry in SYN_SENT), then
  probes `127.0.0.1:22`. Run in a guest whose SYNs are dropped (QEMU user net with
  `restrict=on`; add `--gateway=10.0.2.2` to pfinet with `fsysopts`, since DHCP then
  gives no gateway).

## Tested (v0.4-virtio10, QEMU/KVM q35, UP gnumach)

| Build | `rtfill N` | Pending | ENOBUFS | Loopback probe |
|---|---|---|---|---|
| stock virtio9 | 6000 | 4093 | 1907 (from socket 4054) | ENOBUFS |
| virtio10 | 6000 | 6000 | 0 | OK (4 s) |
| virtio10 | 20000 | 20000 | 0 | OK (16 s) |

pfinet RSS: 2.5 MB idle, 16.4 MB after 6000, 49 MB after 20000. It is not given
back when the sockets close, but does not grow further while idle. SSH kept working.
