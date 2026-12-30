/*
 * Data-parallel worker driving the Zeus library (`libcluster_worker.so`)
 * and synchronizing gradients over TCP with `cluster_server`.
 *
 * Each worker computes gradients on its own shard of the XOR dataset,
 * exchanges them via synchronous AllReduce (mean) through the parameter server,
 * and applies the exact same AdamW update so all workers stay identical.
 *
 * Usage:
 *   ./cluster_worker <host> <port> <steps>
 */
#include <arpa/inet.h>
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

#include "cluster_worker.h"

static int recv_all(int fd, void *buf, size_t n) {
  uint8_t *p = (uint8_t *)buf;
  while (n > 0) {
    ssize_t got = recv(fd, p, n, 0);
    if (got <= 0) return -1;
    p += got;
    n -= (size_t)got;
  }
  return 0;
}

static int send_all(int fd, const void *buf, size_t n) {
  const uint8_t *p = (const uint8_t *)buf;
  while (n > 0) {
    ssize_t sent = send(fd, p, n, 0);
    if (sent <= 0) return -1;
    p += sent;
    n -= (size_t)sent;
  }
  return 0;
}

static double cosine_lr(int step, int total, double max_lr, double min_lr, int warmup) {
  if (warmup > 0 && step < warmup) return max_lr * (double)(step + 1) / (double)warmup;
  if (step >= total) return min_lr;
  double progress = (double)(step - warmup) / (double)(total - warmup);
  return min_lr + 0.5 * (max_lr - min_lr) * (1.0 + cos(3.141592653589793 * progress));
}

int main(int argc, char **argv) {
  if (argc != 4) {
    fprintf(stderr, "usage: %s <host> <port> <steps>\n", argv[0]);
    return 1;
  }
  const char *host = argv[1];
  int port = atoi(argv[2]);
  int steps = atoi(argv[3]);

  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) {
    perror("socket");
    return 1;
  }
  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_port = htons((uint16_t)port);
  if (inet_pton(AF_INET, host, &addr.sin_addr) <= 0) {
    fprintf(stderr, "invalid host: %s\n", host);
    return 1;
  }
  if (connect(fd, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    perror("connect");
    return 1;
  }

  int32_t rank = 0, world_size = 1;
  if (recv_all(fd, &rank, sizeof(rank)) < 0 ||
      recv_all(fd, &world_size, sizeof(world_size)) < 0) {
    fprintf(stderr, "handshake failed\n");
    return 1;
  }

  /* Identical seed on all workers so initial weights match. */
  int64_t param_count = 0;
  if (cluster_worker_init_model(11, &param_count)) {
    fprintf(stderr, "zeus init_model error: %s\n", cluster_worker_error());
    return 1;
  }

  /* Full XOR dataset; each worker takes its own shard (sample % world_size == rank). */
  const float all_x[8] = {0, 0, 0, 1, 1, 0, 1, 1};
  const float all_y[4] = {0, 1, 1, 0};

  float shard_x[8];
  float shard_y[4];
  int64_t shard_n = 0;
  for (int i = 0; i < 4; i++) {
    if (i % world_size == rank) {
      shard_x[shard_n * 2] = all_x[i * 2];
      shard_x[shard_n * 2 + 1] = all_x[i * 2 + 1];
      shard_y[shard_n] = all_y[i];
      shard_n++;
    }
  }

  size_t bytes = sizeof(float) * (size_t)param_count;
  float *grads = (float *)malloc(bytes);
  float *avg_grads = (float *)malloc(bytes);
  if (!grads || !avg_grads) return 1;

  for (int s = 0; s < steps; s++) {
    double local_loss = 0.0;
    if (cluster_worker_step_grads(shard_x, shard_n * 2, shard_y, shard_n, shard_n,
                                  grads, param_count, &local_loss)) {
      fprintf(stderr, "zeus step_grads error: %s\n", cluster_worker_error());
      return 1;
    }

    /* AllReduce mean via Parameter Server. */
    if (send_all(fd, grads, bytes) < 0 || recv_all(fd, avg_grads, bytes) < 0) {
      fprintf(stderr, "[worker %d] network error at step %d\n", rank, s);
      return 1;
    }

    double lr = cosine_lr(s, steps, 0.05, 0.005, 20);
    int64_t done = 0;
    if (cluster_worker_apply_grads(avg_grads, param_count, lr, 5.0, &done)) {
      fprintf(stderr, "zeus apply_grads error: %s\n", cluster_worker_error());
      return 1;
    }

    if (s % 100 == 0 || s == steps - 1) {
      printf("[worker %d/%d] step %d: shard_loss = %.5f, lr = %.4f\n",
             rank, world_size, s, local_loss, lr);
      fflush(stdout);
    }
  }

  float preds[4];
  double total_loss = 0.0;
  if (cluster_worker_eval_model((float *)all_x, 8, (float *)all_y, 4, 4, preds, 4, &total_loss)) {
    fprintf(stderr, "zeus eval_model error: %s\n", cluster_worker_error());
    return 1;
  }
  printf("[worker %d] full XOR loss = %.6f | preds = [%.4f, %.4f, %.4f, %.4f]\n",
         rank, total_loss, preds[0], preds[1], preds[2], preds[3]);

  close(fd);
  free(grads);
  free(avg_grads);
  return 0;
}
