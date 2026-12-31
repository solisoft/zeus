/* Tests of ring.c, with machines that are processes. Compile it with -DWAIT_SECONDS=1. */
#include "ring.h"

#include <arpa/inet.h>
#include <math.h>
#include <signal.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

#define MOST 100003
static float (*got)[MOST]; /* what each machine has, for the others to see */
static char addresses[256];

static void check(int fine, const char *what) {
  if (fine) return;
  fprintf(stderr, "FAIL %s\n", what);
  exit(1);
}

/* Asks the system for `n` ports that are free. */
static void choose(int n) {
  int fds[8];
  addresses[0] = 0;
  for (int i = 0; i < n; i++) {
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_addr.s_addr = htonl(INADDR_LOOPBACK)};
    socklen_t size = sizeof a;
    fds[i] = socket(AF_INET, SOCK_STREAM, 0);
    check(!bind(fds[i], (struct sockaddr *)&a, sizeof a) && !getsockname(fds[i], (struct sockaddr *)&a, &size), "a port");
    sprintf(addresses + strlen(addresses), "%s127.0.0.1:%d", i ? "," : "", ntohs(a.sin_port));
  }
  for (int i = 0; i < n; i++) close(fds[i]);
}

static float value(int machine, size_t i) { return (float)((int)(i % 1000) - 500) * (float)(machine + 1) * 0.25f; }

typedef int job(int me, int machines, size_t count, int small);

static int adds(int me, int machines, size_t count, int small) {
  struct ring ring;
  if (ring_open(&ring, addresses, me, (struct plan){.count = 1})) return 1;
  for (int again = 0; again < 2; again++) {
    for (size_t i = 0; i < count; i++) got[me][i] = value(me, i);
    if (ring_sum(&ring, got[me], count, small)) return 1;
  }
  ring_close(&ring);
  for (size_t i = 0; i < count; i++) {
    float want = value(0, i) * (float)(machines * (machines + 1) / 2);
    /* A byte has 127 steps for the largest of its run, at each of the hops. */
    float room = small ? 125.0f * (float)(machines * (machines + 1)) / 127 * (float)machines : 0;
    if (fabsf(got[me][i] - want) > room) return 1;
  }
  return 0;
}

static int spreads_nan(int me, int machines, size_t count, int small) {
  struct ring ring;
  (void)machines;
  if (ring_open(&ring, addresses, me, (struct plan){.count = 1})) return 1;
  for (size_t i = 0; i < count; i++) got[me][i] = me == 1 && i == 3 ? NAN : 1;
  if (ring_sum(&ring, got[me], count, small)) return 1;
  return !isnan(got[me][3]);
}

/* These say 0 when `ring_sum` or `ring_open` failed, as it must. */
static int loses_one(int me, int machines, size_t count, int small) {
  struct ring ring;
  (void)machines;
  if (ring_open(&ring, addresses, me, (struct plan){.count = 1})) return 1;
  if (me == 1) return 0;
  return !ring_sum(&ring, got[me], count, small);
}

static int waits_for_one(int me, int machines, size_t count, int small) {
  struct ring ring;
  (void)machines;
  if (ring_open(&ring, addresses, me, (struct plan){.count = 1})) return 1;
  if (me == 1) {
    sleep(3);
    return 0;
  }
  time_t from = time(NULL);
  return !ring_sum(&ring, got[me], count, small) || time(NULL) - from > 2;
}

static int disagrees(int me, int machines, size_t count, int small) {
  struct ring ring;
  (void)machines;
  return !ring_open(&ring, addresses, me, (struct plan){.count = 1, .small = me == 1}) && !ring_sum(&ring, got[me], count, small);
}

static int never_meets(int me, int machines, size_t count, int small) {
  struct ring ring;
  (void)machines, (void)count, (void)small;
  return me == 0 && !ring_open(&ring, addresses, me, (struct plan){.count = 1});
}

static int has_a_visitor(int me, int machines, size_t count, int small) {
  if (me == 1) {
    /* Someone else calls the machine 0 first, and says nothing that makes sense. */
    struct sockaddr_in a = {.sin_family = AF_INET, .sin_port = htons((uint16_t)atoi(strchr(addresses, ':') + 1))};
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    int fd;
    for (fd = socket(AF_INET, SOCK_STREAM, 0); connect(fd, (struct sockaddr *)&a, sizeof a); usleep(1000)) {
      close(fd);
      fd = socket(AF_INET, SOCK_STREAM, 0);
    }
    if (write(fd, "GET / HTTP/1.1\r\nHost: a-ring-of-machines\r\n\r\n", 45) != 45) return 1;
  }
  return adds(me, machines, count, small);
}

static void run(const char *what, job *job, int machines, size_t count, int small, int same, double most) {
  struct timespec a, b;
  int failed = 0;
  choose(machines);
  clock_gettime(CLOCK_MONOTONIC, &a);
  for (int me = 0; me < machines; me++) {
    pid_t pid = fork();
    check(pid >= 0, "fork");
    if (!pid) {
      /* What the ring says when it fails is wanted here. */
      if (!same && !freopen("/dev/null", "w", stderr)) _exit(1);
      _exit(job(me, machines, count, small));
    }
  }
  for (int me = 0, status; me < machines; me++) {
    wait(&status);
    failed |= status;
  }
  clock_gettime(CLOCK_MONOTONIC, &b);
  check(!failed, what);
  for (int me = 1; me < machines && same; me++) check(!memcmp(got[0], got[me], count * sizeof(float)), "the same bytes");
  check((double)(b.tv_sec - a.tv_sec) + (double)(b.tv_nsec - a.tv_nsec) / 1e9 < most, "in time");
}

int main(void) {
  got = mmap(NULL, 5 * sizeof *got, PROT_READ | PROT_WRITE, MAP_SHARED | MAP_ANONYMOUS, -1, 0);
  check(got != MAP_FAILED, "memory");
  size_t counts[] = {1, 2, 10, 1000, MOST};
  int machines[] = {1, 2, 3, 5};
  for (int m = 0; m < 4; m++) {
    for (int c = 0; c < 5; c++) {
      for (int small = 0; small < 2; small++) run("a sum", adds, machines[m], counts[c], small, 1, 5);
    }
  }
  run("a number that is not one", spreads_nan, 3, 1000, 0, 0, 5);
  run("a number that is not one, in a byte", spreads_nan, 3, 1000, 1, 0, 5);
  run("a machine that is gone", loses_one, 3, MOST, 0, 0, 1);
  run("a machine that says nothing", waits_for_one, 3, MOST, 0, 0, 5);
  run("machines with two plans", disagrees, 3, 10, 0, 0, 4);
  run("a machine that never comes", never_meets, 2, 10, 0, 0, 4);
  run("a visitor", has_a_visitor, 3, 10, 0, 1, 4);
  printf("ok   ring.c\n");
}
