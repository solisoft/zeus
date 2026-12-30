/* One of the machines that train a model together. It has its part of the examples,
 * and `cluster_worker.zs` computes.
 *
 *   cluster_worker ADDRESS PORT      the address and the port of cluster_server */
#include "cluster.h"
#include "cluster_worker.h"

#define EXAMPLES 4
static const float all_x[EXAMPLES * 2] = {0, 0, 0, 1, 1, 0, 1, 1};
static const float all_y[EXAMPLES] = {0, 1, 1, 0};

static void zeus(int failed) {
  if (!failed) return;
  fprintf(stderr, "zeus: %s\n", cluster_worker_error());
  exit(1);
}

int main(int argc, char **argv) {
  if (argc != 3) {
    fprintf(stderr, "usage: %s ADDRESS PORT\n", argv[0]);
    return 1;
  }
  struct sockaddr_in there = address_of(argv[1], argv[2]);

  /* The server may start a little later. */
  int fd = -1;
  for (int tries = WAIT_SECONDS * 10; ; tries--) {
    fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd >= 0 && !connect(fd, (struct sockaddr *)&there, sizeof there)) break;
    if (tries == 0) {
      perror("cannot reach the server");
      return 1;
    }
    close(fd);
    usleep(100000);
  }
  set_up(fd);

  struct hello hello;
  int64_t count = 0;
  zeus(cluster_worker_param_count(&count));
  if (receive(fd, &hello, sizeof hello) || hello.world_size < 1 || hello.rank < 0) {
    fprintf(stderr, "the server did not greet\n");
    return 1;
  }
  if (hello.param_count != count) {
    fprintf(stderr, "the server expects %d parameters, and this model has %lld\n", hello.param_count, (long long)count);
    return 1;
  }

  /* One example in `world_size`. */
  float x[EXAMPLES * 2], y[EXAMPLES];
  int64_t mine = 0;
  for (int i = hello.rank; i < EXAMPLES; i += hello.world_size) {
    x[mine * 2] = all_x[i * 2];
    x[mine * 2 + 1] = all_x[i * 2 + 1];
    y[mine++] = all_y[i];
  }

  /* How many examples, then their gradients. */
  float *message = calloc((size_t)count + 1, sizeof *message);
  if (!message) return 1;
  message[0] = (float)mine;
  size_t bytes = (size_t)count * sizeof(float);
  for (int step = 0; step < hello.steps; step++) {
    double loss = 0;
    memset(message + 1, 0, bytes);
    if (mine) zeus(cluster_worker_step_grads(x, mine * 2, y, mine, mine, message + 1, count, &loss));
    if (transmit(fd, message, bytes + sizeof(float)) || receive(fd, message + 1, bytes)) {
      fprintf(stderr, "[worker %d] lost the server at step %d\n", hello.rank, step);
      return 1;
    }
    zeus(cluster_worker_apply_grads(message + 1, count, hello.steps));
    if (step % 100 == 0) printf("[worker %d] step %d: loss of its %d examples %.5f\n", hello.rank, step, (int)mine, loss);
  }

  float answers[EXAMPLES];
  zeus(cluster_worker_predict((float *)all_x, EXAMPLES * 2, EXAMPLES, answers, EXAMPLES));
  printf("[worker %d] answers %.4f %.4f %.4f %.4f\n", hello.rank, answers[0], answers[1], answers[2], answers[3]);
  return 0;
}
