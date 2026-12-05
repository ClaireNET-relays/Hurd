/* Listen on 0.0.0.0:PORT like Tor's ORPort; poll + accept4(addr, CLOEXEC|NONBLOCK)
   for SECS seconds, logging every result. */
#define _GNU_SOURCE
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netinet/in.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <time.h>
#include <unistd.h>
int main(int argc, char **argv)
{
	int one = 1, s = socket(AF_INET, SOCK_STREAM, 0), port = atoi(argv[1]), secs = atoi(argv[2]);
	struct sockaddr_in sa = { .sin_family = AF_INET, .sin_port = htons(port) };
	setsockopt(s, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
	if (bind(s, (struct sockaddr *)&sa, sizeof sa) < 0 || listen(s, 16) < 0) { perror("listen"); return 1; }
	fcntl(s, F_SETFL, O_NONBLOCK);
	time_t end = time(NULL) + secs; int ok = 0, err = 0, spins = 0;
	while (time(NULL) < end) {
		struct pollfd p = { s, POLLIN, 0 };
		if (poll(&p, 1, 500) <= 0) { spins = 0; continue; }
		struct sockaddr_storage ss; socklen_t sl = sizeof ss;
		int a = accept4(s, (struct sockaddr *)&ss, &sl, SOCK_CLOEXEC | SOCK_NONBLOCK);
		if (a >= 0) { ok++; close(a); spins = 0; continue; }
		if (errno == EAGAIN) { if (++spins > 100) { printf("SPIN: readable but EAGAIN x100\n"); return 2; } continue; }
		err++; printf("accept4: errno %d (%s)\n", errno, strerror(errno));
		if (++spins > 100) { printf("SPIN: same error x100, queue not draining\n"); return 2; }
	}
	printf("accepted %d, errors %d\n", ok, err);
	return 0;
}
