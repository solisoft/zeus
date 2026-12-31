/* Adds up the numbers of several machines, over TCP.
 *
 * The machines make a ring: each one sends to the next and receives from the one
 * before. Each one sends less than twice the numbers, however many machines there
 * are, and there is no server that carries the numbers of all.
 *
 * Nothing here is secret and nobody is asked who they are: use it on one machine, on
 * a private network, or through a tunnel. Numbers cross as they are in memory, so all
 * the machines must have the same byte order. */
#include <stddef.h>
#include <stdint.h>

/* How long a machine waits while nothing comes from the others. A step must take less. */
#ifndef WAIT_SECONDS
#define WAIT_SECONDS 60
#endif

/* What the machines must agree on before they start. */
struct plan {
  int32_t machines, count, steps, small;
  int64_t text;
};

struct ring {
  int me, machines;
  int before, after; /* connections */
  size_t sent;       /* bytes */
};

/* All return 0, or -1 after a line on stderr that says why. */

/* `addresses` is the same for all, such as "10.0.0.10:19610,10.0.0.11:19610". */
int ring_open(struct ring *ring, const char *addresses, int me, struct plan plan);

/* Puts the sum over all the machines in `xs`, with the same bytes on each. When
 * `small` is 1, a number crosses in one byte instead of four, and loses precision. */
int ring_sum(struct ring *ring, float *xs, size_t count, int small);

void ring_close(struct ring *ring);
