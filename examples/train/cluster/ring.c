#include "ring.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <math.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <sys/time.h>
#include <time.h>
#include <unistd.h>

static int64_t now_ms(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000 + t.tv_nsec / 1000000;
}

static int fail(const struct ring *ring, const char *what) {
  fprintf(stderr, "machine %d: %s\n", ring->me, what);
  return -1;
}

/* ---- the connections ---------------------------------------------------- */

/* Finds the address `n` of the list. Says how many there are when `n` is -1. */
static int address(const char *list, int n, struct sockaddr_in *to) {
  int k = 0;
  while (1) {
    size_t length = strcspn(list, ",");
    char one[64], *port, *end;
    if (length >= sizeof one) return -1;
    memcpy(one, list, length);
    one[length] = 0;
    if (!(port = strchr(one, ':'))) return -1;
    *port++ = 0;
    long number = strtol(port, &end, 10);
    struct sockaddr_in there = {.sin_family = AF_INET, .sin_port = htons((uint16_t)number)};
    if (!*port || *end || number < 1 || number > 65535 || inet_pton(AF_INET, one, &there.sin_addr) != 1) return -1;
    if (k++ == n) *to = there;
    if (!list[length]) return k;
    list += length + 1;
  }
}

/* Never waits in `send` or `recv`: `poll` does, for a while. */
static void set_up(int fd) {
  int on = 1;
  setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, sizeof on);
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL, 0) | O_NONBLOCK);
}

/* Sends to one machine while it receives from another. If each one sent first, large
 * messages would fill the buffers, and all would wait for ever. Gives up when nothing
 * has moved for `wait` milliseconds. */
static int exchange(int to, const void *out, size_t out_n, int from, void *in, size_t in_n, int wait) {
  const char *o = out;
  char *i = in;
  while (out_n > 0 || in_n > 0) {
    struct pollfd fds[2] = {{.fd = out_n ? to : -1, .events = POLLOUT}, {.fd = in_n ? from : -1, .events = POLLIN}};
    int ready = poll(fds, 2, wait);
    if (ready < 0 && errno == EINTR) continue;
    if (ready == 0) errno = ETIMEDOUT;
    if (ready <= 0) return -1;
    if (fds[0].revents) {
      ssize_t n = send(to, o, out_n, 0);
      if (n < 0 && errno != EAGAIN && errno != EINTR) return -1;
      if (n > 0) o += n, out_n -= (size_t)n;
    }
    if (fds[1].revents) {
      ssize_t n = recv(from, i, in_n, 0);
      if (n == 0) errno = ECONNRESET;
      if (n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR)) return -1;
      if (n > 0) i += n, in_n -= (size_t)n;
    }
  }
  return 0;
}

struct hello {
  char name[8];
  int32_t me, unused;
  struct plan plan;
};

int ring_open(struct ring *ring, const char *addresses, int me, struct plan plan) {
  struct sockaddr_in own, next, none;
  *ring = (struct ring){.me = me, .before = -1, .after = -1};
  ring->machines = plan.machines = address(addresses, -1, &none);
  if (ring->machines < 1) return fail(ring, "the machines are given as ADDRESS:PORT,ADDRESS:PORT with numbers");
  if (me < 0 || me >= ring->machines) return fail(ring, "there is no machine with this number in the list");
  if (ring->machines == 1) return 0;
  address(addresses, me, &own);
  address(addresses, (me + 1) % ring->machines, &next);

  /* A closed connection is an error of `send`, not the end of the program. */
  signal(SIGPIPE, SIG_IGN);
  int door = socket(AF_INET, SOCK_STREAM, 0), on = 1;
  setsockopt(door, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
  if (door < 0 || bind(door, (struct sockaddr *)&own, sizeof own) || listen(door, 8)) {
    perror("cannot listen at the address of this machine");
    close(door);
    return -1;
  }

  /* The next machine may start later. Its system answers before it calls `accept`, so
   * no machine waits here for one that waits for it. */
  int64_t until = now_ms() + WAIT_SECONDS * 1000;
  while (1) {
    ring->after = socket(AF_INET, SOCK_STREAM, 0);
    struct timeval soon = {.tv_sec = 5};
    setsockopt(ring->after, SOL_SOCKET, SO_SNDTIMEO, &soon, sizeof soon);
    if (ring->after >= 0 && !connect(ring->after, (struct sockaddr *)&next, sizeof next)) break;
    if (ring->after >= 0) close(ring->after);
    ring->after = -1;
    if (now_ms() > until) {
      close(door);
      return fail(ring, "the next machine does not answer");
    }
    usleep(50000);
  }
  set_up(ring->after);
  struct hello mine, theirs;
  memset(&mine, 0, sizeof mine);
  memcpy(mine.name, "zeusring", 8);
  mine.me = me;
  mine.plan = plan;
  exchange(ring->after, &mine, sizeof mine, -1, NULL, 0, 1000);

  /* Whoever is not one of the machines is sent away. */
  while (ring->before < 0) {
    struct pollfd calls = {.fd = door, .events = POLLIN};
    int64_t left = until - now_ms();
    if (left <= 0 || poll(&calls, 1, (int)left) == 0) {
      close(door);
      return fail(ring, "the machine before this one did not call");
    }
    int fd = accept(door, NULL, NULL);
    if (fd < 0) continue;
    set_up(fd);
    if (exchange(-1, NULL, 0, fd, &theirs, sizeof theirs, 1000) || memcmp(theirs.name, mine.name, 8)) {
      close(fd);
      continue;
    }
    ring->before = fd;
  }
  close(door);
  if (theirs.me != (me + ring->machines - 1) % ring->machines || memcmp(&theirs.plan, &plan, sizeof plan))
    return fail(ring, "the machine before this one has another number, text, model, or list of options");
  return 0;
}

void ring_close(struct ring *ring) {
  if (ring->before >= 0) close(ring->before);
  if (ring->after >= 0) close(ring->after);
  ring->before = ring->after = -1;
}

/* ---- numbers in one byte ------------------------------------------------ */

/* Each run of numbers has its own unit, so a large one makes only its neighbours
 * less precise. */
#define RUN 256

static size_t bytes_of(size_t n, int small) { return small ? n + (n + RUN - 1) / RUN * sizeof(float) : n * sizeof(float); }

static void pack(const float *xs, size_t n, int small, char *to) {
  if (!small) {
    memcpy(to, xs, n * sizeof *xs);
    return;
  }
  for (size_t at = 0; at < n; at += RUN) {
    size_t length = n - at < RUN ? n - at : RUN;
    float most = 0, odd = 0;
    for (size_t i = 0; i < length; i++) {
      float x = fabsf(xs[at + i]);
      if (x > most) most = x;
      odd += x * 0; /* NaN when one is infinite, or not a number */
    }
    /* Under that, one byte cannot hold how many units there are. */
    float unit = (most > 1e-30f ? most / 127 : 0) + odd;
    memcpy(to, &unit, sizeof unit);
    to += sizeof unit;
    for (size_t i = 0; i < length; i++) *to++ = unit > 0 ? (signed char)lrintf(xs[at + i] / unit) : 0;
  }
}

static void unpack(const char *from, size_t n, int small, int add, float *xs) {
  for (size_t at = 0; at < n; at += RUN) {
    size_t length = n - at < RUN ? n - at : RUN;
    float run[RUN];
    if (small) {
      float unit;
      memcpy(&unit, from, sizeof unit);
      from += sizeof unit;
      for (size_t i = 0; i < length; i++) run[i] = (float)(signed char)*from++ * unit;
    } else {
      memcpy(run, from, length * sizeof *run);
      from += length * sizeof *run;
    }
    for (size_t i = 0; i < length; i++) xs[at + i] = add ? xs[at + i] + run[i] : run[i];
  }
}

/* ---- the sum ------------------------------------------------------------ */

/* Where the part `k` of `machines` starts. */
static size_t start_of(size_t count, int machines, int k) {
  size_t all = (size_t)machines, one = (size_t)k;
  return count / all * one + (count % all < one ? count % all : one);
}

int ring_sum(struct ring *ring, float *xs, size_t count, int small) {
  int w = ring->machines, me = ring->me;
  if (w == 1) return 0;
  size_t most = bytes_of(count / (size_t)w + 1, small);
  char *out = malloc(most), *in = malloc(most);
  int failed = !out || !in;
  if (failed) errno = ENOMEM;

  /* Each part goes round the ring. For the first w - 1 hops, each machine adds its
   * numbers and sends the sum on. The last one has the whole sum, and for the next
   * w - 1 hops the same bytes go to all the others. */
  for (int hop = 0; hop < 2 * (w - 1) && !failed; hop++) {
    int k = (me - hop + 2 * w) % w, l = (k + w - 1) % w, gathers = hop >= w - 1;
    size_t k_at = start_of(count, w, k), k_n = start_of(count, w, k + 1) - k_at;
    size_t l_at = start_of(count, w, l), l_n = start_of(count, w, l + 1) - l_at;
    if (hop <= w - 1) pack(xs + k_at, k_n, small, out);
    /* This machine keeps what the others will get. */
    if (hop == w - 1) unpack(out, k_n, small, 0, xs + k_at);
    failed = exchange(ring->after, out, bytes_of(k_n, small), ring->before, in, bytes_of(l_n, small),
                      WAIT_SECONDS * 1000);
    if (failed) break;
    ring->sent += bytes_of(k_n, small);
    unpack(in, l_n, small, !gathers, xs + l_at);
    char *swap = out;
    out = in, in = swap;
  }
  if (failed) fprintf(stderr, "machine %d: another machine is gone: %s\n", me, strerror(errno));
  free(out);
  free(in);
  return failed ? -1 : 0;
}
