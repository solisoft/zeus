/* What cluster_server.c and cluster_worker.c share: the messages between them.
 *
 * The server greets a worker with a `struct hello`. Then, at each step, a worker
 * sends how many examples it had and its gradients, and gets the mean of all the
 * examples back. Numbers cross as they are in memory, so all the machines must
 * have the same byte order.
 *
 * Nothing here is secret and nobody is asked who they are: use it on one machine,
 * on a private network, or through a tunnel. */
#include <arpa/inet.h>
#include <errno.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <unistd.h>

/* How long one side waits for the other before it gives up. A step must take less. */
#ifndef WAIT_SECONDS
#define WAIT_SECONDS 60
#endif

struct hello {
  int32_t rank, world_size, param_count, steps;
};

/* All of it or nothing: 0, or -1 when the other side is gone or says nothing. */
static int receive(int fd, void *to, size_t n) {
  char *p = to;
  while (n > 0) {
    ssize_t got = recv(fd, p, n, 0);
    if (got < 0 && errno == EINTR) continue;
    if (got <= 0) return -1;
    p += got;
    n -= (size_t)got;
  }
  return 0;
}

static int transmit(int fd, const void *from, size_t n) {
  const char *p = from;
  while (n > 0) {
    ssize_t sent = send(fd, p, n, 0);
    if (sent < 0 && errno == EINTR) continue;
    if (sent <= 0) return -1;
    p += sent;
    n -= (size_t)sent;
  }
  return 0;
}

static void set_up(int fd) {
  struct timeval wait = {.tv_sec = WAIT_SECONDS};
  int on = 1;
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, sizeof wait);
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, sizeof wait);
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
  /* A closed connection is an error of `send`, not the end of the program. */
  signal(SIGPIPE, SIG_IGN);
}

static int whole(const char *text, int most) {
  char *end;
  long n = strtol(text, &end, 10);
  return *text && !*end && n > 0 && n <= most ? (int)n : 0;
}

static struct sockaddr_in address_of(const char *address, const char *port) {
  struct sockaddr_in to = {.sin_family = AF_INET, .sin_port = htons((uint16_t)whole(port, 65535))};
  if (!to.sin_port || inet_pton(AF_INET, address, &to.sin_addr) != 1) {
    fprintf(stderr, "%s:%s is not an address and a port\n", address, port);
    exit(1);
  }
  return to;
}
