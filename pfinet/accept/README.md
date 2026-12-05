# pfinet: accept() returns ENOTCONN for a reset connection

Fix for the bug reported to bug-hurd on 30 Nov 2026 ("pfinet and lwip: accept()
on a non-blocking listener returns ENOTCONN instead of ECONNABORTED for a reset
connection"). Samuel Thibault agreed with fixing it in `inet_accept()` (option 1).
Not sent upstream yet.

| File | Target | Applies with |
|---|---|---|
| `0001-pfinet-Return-ECONNABORTED-from-accept-for-a-reset-c.patch` | bug-hurd@gnu.org | `git am` on savannah `hurd.git` master (`af_inet.c` blob `0e52a72cca99`) |
| `pfinet-accept-econnaborted.patch` | Debian `hurd` source package | quilt (`debian/patches/series`) |

## The bug

When the client resets a connection before the server calls accept():

1. `S_socket_accept()` passes `sock->flags` to `inet_accept()`.
2. For a non-blocking listener, `inet_accept()` takes
   `if (flags & O_NONBLOCK) goto do_half_success;` and returns the closed socket
   as a success, skipping the `TCP_CLOSE` check.
3. `make_sockaddr_port(newsock, 1, ...)` calls `inet_getname(peer=1)`, which
   returns `-ENOTCONN`, so accept()/accept4() fail with ENOTCONN.

Tor treats anything but EAGAIN/ECONNABORTED from accept() as fatal and closes the
listener.

## The fix

Check `sk2->state == TCP_CLOSE` before the `O_NONBLOCK` shortcut and return
`-ECONNABORTED` on both paths. The dead connection is dropped, so the queue still
drains.

Copying the existing blocking-path checks as they were would not have been enough:
`tcp_reset()` sets `sk->err = ECONNRESET`, so the blocking path took
`do_connect_err` and returned **ECONNRESET**, not ECONNABORTED as the bug report
assumed. With this patch a blocking listener also gets ECONNABORTED for a reset
connection (as on BSD). That behaviour change is stated in the commit message.

IPv6 stream sockets use the same `inet_accept()`, so they are covered too.

## Building (Debian GNU/Hurd guest or the build VM)

```sh
apt-get source hurd && cd hurd-0.9.git20261028
cp pfinet-accept-econnaborted.patch debian/patches/ \
  && echo pfinet-accept-econnaborted.patch >> debian/patches/series
quilt push -a          # or let dpkg-buildpackage apply it
dch -l~pfinet "pfinet: return ECONNABORTED from accept for a reset connection"
DEB_BUILD_OPTIONS="nocheck noddebs" dpkg-buildpackage -b -us -uc
```

To try the new pfinet without installing the package, run the built binary as an
active translator with the current options:

```sh
showtrans /servers/socket/2          # note the current arguments
settrans -fga /servers/socket/2 /path/to/build/pfinet/pfinet <same arguments>
```

`settrans -fga /servers/socket/2 /hurd/pfinet <same arguments>` puts the stock one
back.

## Tests

Run by ClaireNET-Hurd on 2 Dec 2026 on the hurd `~virtio11` build, which carries this
patch byte for byte (QEMU/KVM q35, virtio-scsi behind a root port, 1 GiB; reset clients
from the host through slirp `hostfwd`, closing with `SO_LINGER {1,0}`; each run ends
with one normal client). Details on PR #8.

| Test | virtio10 (without the patch) | virtio11 (with the patch) |
|---|---|---|
| `accept4srv`, non-blocking, 20 resets | 20 x ENOTCONN | 20 x ECONNABORTED, next client accepted |
| Blocking `accept()` after 20 queued resets | (ECONNRESET, by code reading) | 20 x ECONNABORTED, queue drains, next client accepted |
| Non-blocking `select` + `accept`, 20 resets | | 18 x ECONNABORTED, 3 accepted (2 resets lost the race + the normal client), no ENOTCONN |
| Stock Debian `tor 0.4.9.16-1`, ORPort reset flood (50 + 20 resets) | `accept() failed: Transport endpoint is not connected. Closing listener.` on the first reset | nothing logged; ORPort stays open and accepts |
| Regression tests A-D (SSH, apt, Tor bootstrap), upgrade from virtio10 | | 42/42 each |

Not yet run: IPv6.

## Not covered

lwip has the same bug (and is about a fifth of pfinet's throughput here); this
patch only fixes pfinet.
