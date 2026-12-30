#include "kernel.h"

static void mul(const F *a, const F *b, F *c, I n) {
  for (I i = 0; i < n; i++)
    for (I k = 0; k < n; k++) {
      F x = a[i * n + k];
      for (I j = 0; j < n; j++) c[i * n + j] += x * b[k * n + j];
    }
}
static I matmul(I n) {
  F *a = malloc(n * n * 8), *b = malloc(n * n * 8), *c = calloc(n * n, 8);
  for (I i = 0; i < n * n; i++) {
    a[i] = i % 7;
    b[i] = i % 5;
  }
  mul(a, b, c, n);
  F s = 0;
  for (I i = 0; i < n * n; i++) s += c[i];
  free(a);
  free(b);
  free(c);
  return (I)s;
}
RUN(matmul(400))
