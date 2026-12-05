/* rtfill: fill pfinet's IPv4 route cache with referenced entries, then
   test a loopback connect().  Each socket does a non-blocking connect()
   to a distinct unreachable address (198.18.0.0/15), so it stays in
   SYN_SENT and pins its route cache entry.
   Usage: rtfill N [port-for-loopback-probe]   (run as root) */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/resource.h>
#include <netinet/in.h>
#include <arpa/inet.h>

static int probe(int port)
{
  int s = socket(AF_INET, SOCK_STREAM, 0);
  struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(port) };
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (s < 0) { printf("probe socket: %s\n", strerror(errno)); return -1; }
  int r = connect(s, (struct sockaddr *) &a, sizeof a);
  printf("probe connect 127.0.0.1:%d: %s\n", port, r == 0 ? "OK" : strerror(errno));
  close(s);
  return r;
}

int main(int argc, char **argv)
{
  int n = argc > 1 ? atoi(argv[1]) : 6000;
  int port = argc > 2 ? atoi(argv[2]) : 22;
  struct rlimit rl = { n + 64, n + 64 };
  if (setrlimit(RLIMIT_NOFILE, &rl) < 0)
    perror("setrlimit");
  probe(port);
  int ok = 0, enobufs = 0, other = 0, first_enobufs = -1;
  for (int i = 0; i < n; i++) {
    int s = socket(AF_INET, SOCK_STREAM, 0);
    if (s < 0) { printf("socket %d: %s\n", i, strerror(errno)); break; }
    fcntl(s, F_SETFL, O_NONBLOCK);
    struct sockaddr_in a = { .sin_family = AF_INET, .sin_port = htons(9) };
    a.sin_addr.s_addr = htonl(0xC6120000u + 1 + i);   /* 198.18.0.1 + i */
    int r = connect(s, (struct sockaddr *) &a, sizeof a);
    if (r == 0 || errno == EINPROGRESS) ok++;
    else if (errno == ENOBUFS) { if (first_enobufs < 0) first_enobufs = i; enobufs++; close(s); }
    else { if (other++ < 5) printf("connect %d: %s\n", i, strerror(errno)); close(s); }
  }
  printf("n=%d pending=%d enobufs=%d (first at %d) other=%d\n",
         n, ok, enobufs, first_enobufs, other);
  int r = probe(port);
  printf("RESULT: %s\n", (enobufs == 0 && r == 0) ? "PASS" : "FAIL");
  return 0;   /* sockets close on exit */
}
