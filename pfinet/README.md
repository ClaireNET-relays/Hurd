# pfinet fixes

Two bugs in Hurd's `pfinet` (the Linux-derived TCP/IP server) found while
running a busy Tor relay. Both are separate from the virtio series and go to
bug-hurd@gnu.org on their own. Neither has been sent yet.

| Path | Bug | Fix |
|---|---|---|
| [`route-cache/`](route-cache/) | The IPv4 route cache held only 4,096 entries, so above about 4,850 connections `connect()` failed with ENOBUFS (loopback included) | Route cache max 32,768, hash divisor 2,048; shipped from virtio10 |
| [`accept/`](accept/) | `accept()` on a non-blocking listener returned ENOTCONN for a connection reset before accept, which made Tor close its ORPort | Return ECONNABORTED; shipped from virtio11 |
| [`bug-hurd/`](bug-hurd/) | Drafts of the bug reports for bug-hurd | |

Each patch comes in two forms: `git am` against Hurd, and a quilt patch for
Debian's `hurd` package.
