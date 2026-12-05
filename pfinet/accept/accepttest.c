/* accepttest: queue N connections on a 127.0.0.1 listener, reset each one
   from the client side (SO_LINGER {1,0} + close) before the server accepts,
   then add one normal connection and accept until it arrives.
   Usage: accepttest MODE N
     nb4    non-blocking listener, poll + accept4(addr, SOCK_CLOEXEC|SOCK_NONBLOCK)  (Tor's case)
     nb     non-blocking listener, poll + accept(addr)
     nbnull non-blocking listener, poll + accept(NULL)
     blk    blocking listener, accept(addr)
   Prints each errno and a summary.  PASS = no failure other than
   ECONNABORTED, and the normal connection is accepted.  (Linux drops reset
   connections from the queue, so it shows 0 failures; pfinet reports one
   per reset.  Stock pfinet: ENOTCONN on non-blocking listeners, ECONNRESET
   on blocking ones.) */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <unistd.h>

static struct sockaddr_in sa;

static int client(int reset)
{
  int c = socket(AF_INET, SOCK_STREAM, 0);
  if (c < 0 || connect(c, (struct sockaddr *) &sa, sizeof sa) < 0)
    { perror("client connect"); return -1; }
  if (reset)
    {
      struct linger l = { 1, 0 };
      setsockopt(c, SOL_SOCKET, SO_LINGER, &l, sizeof l);
      close(c);
      return 0;
    }
  return c;
}

int main(int argc, char **argv)
{
  const char *mode = argc > 1 ? argv[1] : "nb4";
  int n = argc > 2 ? atoi(argv[2]) : 20;
  int nonblock = strcmp(mode, "blk") != 0;
  int s = socket(AF_INET, SOCK_STREAM, 0), one = 1;
  socklen_t sl = sizeof sa;
  sa.sin_family = AF_INET;
  sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
  if (bind(s, (struct sockaddr *) &sa, sizeof sa) < 0 || listen(s, 128) < 0
      || getsockname(s, (struct sockaddr *) &sa, &sl) < 0)
    { perror("listen"); return 1; }
  if (nonblock)
    fcntl(s, F_SETFL, O_NONBLOCK);
  alarm(30);

  for (int i = 0; i < n; i++)
    client(1);
  sleep(1);                     /* let the RSTs arrive */
  int good = client(0);         /* one normal connection, kept open */

  int ok = 0, aborted = 0, other = 0, spins = 0, counts[256] = { 0 };
  while (!ok)
    {
      if (nonblock)
        {
          struct pollfd p = { s, POLLIN, 0 };
          if (poll(&p, 1, 2000) <= 0) { printf("poll: nothing readable\n"); break; }
        }
      struct sockaddr_storage ss;
      socklen_t l = sizeof ss;
      int a;
      if (!strcmp(mode, "nb4"))
        a = accept4(s, (struct sockaddr *) &ss, &l, SOCK_CLOEXEC | SOCK_NONBLOCK);
      else if (!strcmp(mode, "nbnull"))
        a = accept(s, NULL, NULL);
      else
        a = accept(s, (struct sockaddr *) &ss, &l);
      if (a >= 0) { ok = 1; close(a); break; }
      if (errno == EAGAIN && ++spins < 100) continue;
      if (errno >= 0 && errno < 256) counts[errno]++;
      if (errno == ECONNABORTED) aborted++; else other++;
      if (aborted + other > n + 5) { printf("too many errors, queue not draining\n"); break; }
    }
  for (int e = 0; e < 256; e++)
    if (counts[e])
      printf("  errno %d (%s) x%d\n", e, strerror(e), counts[e]);
  printf("mode=%s resets=%d ECONNABORTED=%d other=%d normal-accepted=%s\n",
         mode, n, aborted, other, ok ? "yes" : "NO");
  printf("RESULT: %s\n", (ok && other == 0) ? "PASS" : "FAIL");
  if (good >= 0) close(good);
  return 0;
}
