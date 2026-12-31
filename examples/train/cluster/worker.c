/* One of the machines that train a Transformer together. `model.zs` computes, and
 * `ring.c` adds up the gradients of all.
 *
 *   worker MACHINES ME TEXT STEPS [--small] [--file FILE] [--start TEXT]
 *
 * MACHINES is the same for all, such as 10.0.0.10:19610,10.0.0.11:19610, and ME is
 * the place of this one in the list, from 0. All of them need the same TEXT. The
 * machine 0 goes on from FILE when it is there, and writes it as it goes. */
#include "model.h"
#include "ring.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

/* How often the machine 0 writes FILE. */
#define SAVE 100

static void zeus(int failed) {
  if (!failed) return;
  fprintf(stderr, "zeus: %s\n", model_error());
  exit(1);
}

static void net(int failed) {
  if (failed) exit(1);
}

/* All take the state of the machine 0: the others add nothing but zeros to it. So
 * they start from its file, and machines whose processors round in two ways do not
 * drift apart. */
static int64_t share(struct ring *ring, float *state, int64_t size) {
  int64_t done;
  memset(state, 0, (size_t)size * sizeof *state);
  if (ring->me == 0) zeus(model_give(state, size));
  net(ring_sum(ring, state, (size_t)size, 0));
  zeus(model_take(state, size, &done));
  return done;
}

int main(int argc, char **argv) {
  const char *file = NULL, *start = "The ";
  int small = 0, wrong = argc < 5;
  for (int i = 5; i < argc; i++) {
    if (!strcmp(argv[i], "--small")) small = 1;
    else if (!strcmp(argv[i], "--file") && i + 1 < argc) file = argv[++i];
    else if (!strcmp(argv[i], "--start") && i + 1 < argc) start = argv[++i];
    else wrong = 1;
  }
  int steps = wrong ? 0 : atoi(argv[4]);
  if (steps < 1) {
    fprintf(stderr, "usage: %s MACHINES ME TEXT STEPS [--small] [--file FILE] [--start TEXT]\n", argv[0]);
    return 1;
  }

  int64_t count, mark, written;
  zeus(model_open(argv[3], (int64_t)strlen(argv[3]), &count));
  zeus(model_text_mark(&mark));
  struct ring ring;
  struct plan plan = {.count = (int32_t)count, .steps = steps, .small = small, .text = mark};
  net(ring_open(&ring, argv[1], atoi(argv[2]), plan));

  int64_t size = 3 * count + 1;
  float *state = malloc((size_t)size * sizeof *state), *gradients = malloc((size_t)count * sizeof *gradients);
  if (!state || !gradients) return 1;
  if (file && ring.me == 0) zeus(model_load(file, (int64_t)strlen(file)));
  int64_t first = share(&ring, state, size), done = first;
  if (first && ring.me == 0) printf("goes on after step %lld\n", (long long)first);

  struct timespec from, to;
  clock_gettime(CLOCK_MONOTONIC, &from);
  ring.sent = 0;
  while (done < steps) {
    double loss;
    zeus(model_step_grads(ring.me, ring.machines, gradients, count, &loss));
    net(ring_sum(&ring, gradients, (size_t)count, small));
    zeus(model_apply_grads(gradients, count, steps, &done));
    if (done % 50 == 0 || done == steps) {
      float all = (float)loss;
      net(ring_sum(&ring, &all, 1, 0));
      if (ring.me == 0) printf("step %lld: loss %.3f\n", (long long)done, all);
      fflush(stdout);
    }
    if (done % SAVE == 0 || done == steps) {
      share(&ring, state, size);
      if (file && ring.me == 0) zeus(model_save(file, (int64_t)strlen(file)));
    }
  }
  clock_gettime(CLOCK_MONOTONIC, &to);
  if (ring.me == 0 && done > first) {
    double seconds = (double)(to.tv_sec - from.tv_sec) + (double)(to.tv_nsec - from.tv_nsec) / 1e9;
    printf("%.0f steps a second, %.0f KB sent for each\n", (double)(done - first) / seconds,
           (double)ring.sent / (double)(done - first) / 1024);
  }

  char *text;
  zeus(model_write(start, (int64_t)strlen(start), 40, &text, &written));
  printf("machine %d writes: ", ring.me);
  fwrite(text, 1, (size_t)written, stdout);
  printf("\n");
  model_free(text);
  ring_close(&ring);
  free(state);
  free(gradients);
}
