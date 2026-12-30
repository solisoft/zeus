/*
 * Minimal synchronous TCP Parameter Server for Zeus data-parallel training.
 *
 * Accepts `world_size` worker connections, and for each of `steps` iterations:
 *   1. Receives a gradient vector (`param_count` float32 values) from each worker.
 *   2. Averages all gradient vectors across workers.
 *   3. Broadcasts the averaged gradient vector back to every worker.
 *
 * Usage:
 *   ./cluster_server <port> <world_size> <param_count> <steps>
 */
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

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

int main(int argc, char **argv) {
  if (argc != 5) {
    fprintf(stderr, "usage: %s <port> <world_size> <param_count> <steps>\n", argv[0]);
    return 1;
  }
  int port = atoi(argv[1]);
  int world_size = atoi(argv[2]);
  int param_count = atoi(argv[3]);
  int steps = atoi(argv[4]);

  if (world_size <= 0 || param_count <= 0 || steps <= 0) {
    fprintf(stderr, "invalid arguments\n");
    return 1;
  }

  int srv = socket(AF_INET, SOCK_STREAM, 0);
  if (srv < 0) {
    perror("socket");
    return 1;
  }
  int opt = 1;
  setsockopt(srv, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt));

  struct sockaddr_in addr;
  memset(&addr, 0, sizeof(addr));
  addr.sin_family = AF_INET;
  addr.sin_addr.s_addr = INADDR_ANY;
  addr.sin_port = htons((uint16_t)port);

  if (bind(srv, (struct sockaddr *)&addr, sizeof(addr)) < 0) {
    perror("bind");
    close(srv);
    return 1;
  }
  if (listen(srv, world_size) < 0) {
    perror("listen");
    close(srv);
    return 1;
  }

  printf("[server] listening on port %d for %d workers (%d params, %d steps)\n",
         port, world_size, param_count, steps);
  fflush(stdout);

  int *clients = (int *)malloc(sizeof(int) * (size_t)world_size);
  if (!clients) return 1;

  for (int r = 0; r < world_size; r++) {
    clients[r] = accept(srv, NULL, NULL);
    if (clients[r] < 0) {
      perror("accept");
      return 1;
    }
    int32_t rank_msg = (int32_t)r;
    int32_t world_msg = (int32_t)world_size;
    if (send_all(clients[r], &rank_msg, sizeof(rank_msg)) < 0 ||
        send_all(clients[r], &world_msg, sizeof(world_msg)) < 0) {
      fprintf(stderr, "[server] failed to handshake worker %d\n", r);
      return 1;
    }
  }

  size_t bytes = sizeof(float) * (size_t)param_count;
  float *acc = (float *)malloc(bytes);
  float *tmp = (float *)malloc(bytes);
  if (!acc || !tmp) return 1;

  for (int s = 0; s < steps; s++) {
    memset(acc, 0, bytes);
    for (int r = 0; r < world_size; r++) {
      if (recv_all(clients[r], tmp, bytes) < 0) {
        fprintf(stderr, "[server] lost worker %d at step %d\n", r, s);
        return 1;
      }
      for (int i = 0; i < param_count; i++) {
        acc[i] += tmp[i];
      }
    }
    float inv = 1.0f / (float)world_size;
    for (int i = 0; i < param_count; i++) {
      acc[i] *= inv;
    }
    for (int r = 0; r < world_size; r++) {
      if (send_all(clients[r], acc, bytes) < 0) {
        fprintf(stderr, "[server] failed sending to worker %d at step %d\n", r, s);
        return 1;
      }
    }
  }

  printf("[server] finished %d synchronized steps\n", steps);
  for (int r = 0; r < world_size; r++) close(clients[r]);
  close(srv);
  free(clients);
  free(acc);
  free(tmp);
  return 0;
}
