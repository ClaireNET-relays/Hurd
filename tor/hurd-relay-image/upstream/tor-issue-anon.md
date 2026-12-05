Project: tpo/core/tor
Title: GNU/Hurd: accept() fails with ENOTCONN for a reset connection, and Tor closes the ORPort listener
Confidential: no

----- description (paste everything below this line) -----
### Summary

On GNU/Hurd, when a client resets a TCP connection before Tor accepts it, `accept()` fails with `ENOTCONN`, not `ECONNABORTED` as on Linux and the BSDs. `ERRNO_IS_ACCEPT_EAGAIN()` only treats `ECONNABORTED` as "they hung up before we could accept()", so Tor closes the listener instead:

```
[warn] accept() failed: Transport endpoint is not connected. Closing listener.
```

The ORPort then stays closed until listeners are next retried (30-40 s each time). On a public relay running on Debian GNU/Hurd amd64 this happened 9 times in the first 50 minutes.

### Cause

This is a Hurd bug: its TCP/IP server (pfinet) skips the `TCP_CLOSE` → `ECONNABORTED` check on the non-blocking `accept()` path, then fails while reading the closed socket's peer address and returns `ENOTCONN`. POSIX requires `ECONNABORTED` here, so we're also reporting it to bug-hurd. But existing Hurd systems will keep returning `ENOTCONN` for some time, and Tor already tolerates the equivalent error on other systems.

This is the same failure that commit 5d53828c5 ("Handle more errnos from accept() without closing the connection", 0.0.9pre5) fixed for `ECONNABORTED` in 2004.

### Why it's safe to ignore ENOTCONN here

- `accept()` on a listening socket has no other meaning for `ENOTCONN` on any platform.
- The failed `accept()` removes the dead connection from the queue, so retrying cannot spin. Tested: 20 resets gave 20 `ENOTCONN` failures, then the next connection was accepted normally.
- It never reports a dead listener on Hurd. When pfinet itself is killed, the listener goes silent instead (`poll()` never fires, and `accept()` returns no error), so treating `ENOTCONN` as transient doesn't hide a real failure.

### Testing

- Reproduction in QEMU (Debian GNU/Hurd amd64, e1000): connect from outside the guest, set `SO_LINGER {1, 0}`, close.
  - Unpatched 0.4.9.17: closes the ORPort listener on the first reset.
  - Patched: 30 resets, listener stays open, the next connection is accepted.
- In production on a public relay since 2026-11-29 23:36 UTC (Debian's 0.4.9.17 package plus this change):
  - 0 `accept() failed` lines since, versus 9 in the 50 minutes before.
  - The change is in `src/lib/net/socket.h` and applies unchanged to maint-0.4.8, maint-0.4.9 and main.
- Not yet run: Tor's own `make check` on Linux.

### Patch

Based on maint-0.4.8; it merges cleanly into maint-0.4.9 and main. The changes file says `Fixes bug NNNNN`: please replace `NNNNN` with this issue's number (and rename the file to `changes/bugNNNNN`), since anonymous tickets don't have a number until approved.

```diff
Subject: [PATCH] Treat ENOTCONN from accept() as a client that hung up

GNU/Hurd's TCP/IP server (pfinet) fails accept() with ENOTCONN, where
Linux and the BSDs fail it with ECONNABORTED, when a pending connection
was reset by the client before it was accepted. Tor only treated
ECONNABORTED as harmless, so on Hurd each such reset logged
"accept() failed: Transport endpoint is not connected. Closing
listener." and closed the listener until it was next retried.

The failed accept() removes the dead connection from the queue, so
retrying cannot spin. ENOTCONN is not otherwise a meaningful accept()
error on a listening socket.

Co-Authored-By: Claude Opus 5.5 <noreply@anthropic.com>
---
 changes/bug_hurd_accept_enotconn | 5 +++++
 src/lib/net/socket.h             | 4 +++-
 2 files changed, 8 insertions(+), 1 deletion(-)
 create mode 100644 changes/bug_hurd_accept_enotconn

diff --git a/changes/bug_hurd_accept_enotconn b/changes/bug_hurd_accept_enotconn
new file mode 100644
index 000000000..65c5d972f
--- /dev/null
+++ b/changes/bug_hurd_accept_enotconn
@@ -0,0 +1,5 @@
+  o Minor bugfixes (portability, GNU/Hurd):
+    - Treat ENOTCONN from accept() like ECONNABORTED: on GNU/Hurd it means
+      a client reset its connection before we accepted it. Previously, each
+      such reset made Tor close the listener (such as the ORPort) until
+      listeners were next retried. Fixes bug NNNNN; bugfix on 0.0.9pre5.
diff --git a/src/lib/net/socket.h b/src/lib/net/socket.h
index bb44d49b6..e6e61a373 100644
--- a/src/lib/net/socket.h
+++ b/src/lib/net/socket.h
@@ -103,8 +103,10 @@ const char *tor_socket_strerror(int e);
 #define ERRNO_IS_EINTR(e)            ((e) == EINTR || 0)
 #define ERRNO_IS_EINPROGRESS(e)      ((e) == EINPROGRESS || 0)
 #define ERRNO_IS_CONN_EINPROGRESS(e) ((e) == EINPROGRESS || 0)
+/* GNU/Hurd's pfinet reports ENOTCONN, rather than ECONNABORTED, when a
+ * pending connection was reset by the client before we accepted it. */
 #define ERRNO_IS_ACCEPT_EAGAIN(e) \
-  (ERRNO_IS_EAGAIN(e) || (e) == ECONNABORTED)
+  (ERRNO_IS_EAGAIN(e) || (e) == ECONNABORTED || (e) == ENOTCONN)
 #define ERRNO_IS_RESOURCE_LIMIT(e) \
   ((e) == EMFILE || (e) == ENFILE || (e) == ENOBUFS || (e) == ENOMEM)
 #define ERRNO_IS_EADDRINUSE(e)       (((e) == EADDRINUSE) || 0)
```
