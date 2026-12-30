/* Adds up the gradients of several workers, and gives each one the mean.
 *
 *   cluster_server ADDRESS PORT WORKERS PARAMETERS STEPS
 *
 * ADDRESS is the one it listens on: 127.0.0.1 for workers on the same machine, or
 * that of this machine on a private network. See cluster.h. */
#include <poll.h>

#include "cluster.h"

int main(int argc, char **argv) {
  if (argc != 6) {
    fprintf(stderr, "usage: %s ADDRESS PORT WORKERS PARAMETERS STEPS\n", argv[0]);
    return 1;
  }
  struct sockaddr_in here = address_of(argv[1], argv[2]);
  struct hello hello = {0, whole(argv[3], 1024), whole(argv[4], 1 << 30), whole(argv[5], 1 << 30)};
  if (!hello.world_size || !hello.param_count || !hello.steps) {
    fprintf(stderr, "WORKERS, PARAMETERS and STEPS are whole numbers from 1\n");
    return 1;
  }

  int door = socket(AF_INET, SOCK_STREAM, 0), on = 1;
  setsockopt(door, SOL_SOCKET, SO_REUSEADDR, &on, sizeof on);
  if (door < 0 || bind(door, (struct sockaddr *)&here, sizeof here) || listen(door, hello.world_size)) {
    perror("cannot listen");
    return 1;
  }

  /* A message is the number of examples, then the gradients. */
  size_t count = (size_t)hello.param_count, bytes = (count + 1) * sizeof(float);
  int *workers = calloc((size_t)hello.world_size, sizeof *workers);
  float *message = malloc(bytes);
  double *sum = malloc(count * sizeof *sum);
  if (!workers || !message || !sum) return 1;

  for (int r = 0; r < hello.world_size; r++) {
    struct pollfd knock = {.fd = door, .events = POLLIN};
    if (poll(&knock, 1, WAIT_SECONDS * 1000) != 1 || (workers[r] = accept(door, NULL, NULL)) < 0) {
      fprintf(stderr, "[server] %d of %d workers came\n", r, hello.world_size);
      return 1;
    }
    set_up(workers[r]);
    hello.rank = r;
    if (transmit(workers[r], &hello, sizeof hello)) return 1;
  }

  for (int step = 0; step < hello.steps; step++) {
    double examples = 0;
    memset(sum, 0, count * sizeof *sum);
    for (int r = 0; r < hello.world_size; r++) {
      if (receive(workers[r], message, bytes) || !(message[0] >= 0)) {
        fprintf(stderr, "[server] lost worker %d at step %d\n", r, step);
        return 1;
      }
      /* A worker with twice the examples counts twice. */
      examples += message[0];
      for (size_t i = 0; i < count; i++) sum[i] += (double)message[0] * message[i + 1];
    }
    if (examples == 0) {
      fprintf(stderr, "[server] no worker had an example at step %d\n", step);
      return 1;
    }
    for (size_t i = 0; i < count; i++) message[i + 1] = (float)(sum[i] / examples);
    for (int r = 0; r < hello.world_size; r++) {
      if (transmit(workers[r], message + 1, count * sizeof(float))) {
        fprintf(stderr, "[server] lost worker %d at step %d\n", r, step);
        return 1;
      }
    }
  }
  printf("[server] %d steps\n", hello.steps);
  return 0;
}
