#include "kernel.h"

static I lu(I n) {
  F *a = malloc(n * n * 8);
  for (I i = 0; i < n; i++)
    for (I j = 0; j < n; j++) a[i * n + j] = i == j ? n : (F)((i * j) % 13) / 13;
  for (I k = 0; k < n; k++)
    for (I i = k + 1; i < n; i++) {
      F f = a[i * n + k] / a[k * n + k];
      a[i * n + k] = f;
      for (I j = k + 1; j < n; j++) a[i * n + j] -= f * a[k * n + j];
    }
  F s = 0;
  for (I i = 0; i < n * n; i++) s += a[i];
  free(a);
  return (I)(s * 1000);
}
RUN(lu(400))
