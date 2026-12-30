#include "kernel.h"

static I floyd(I n) {
  I *d = malloc(n * n * 8);
  I x = 42;
  for (I i = 0; i < n * n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    d[i] = 1 + (x >> 16) % 1000;
  }
  for (I k = 0; k < n; k++)
    for (I i = 0; i < n; i++) {
      I a = d[i * n + k];
      for (I j = 0; j < n; j++) {
        I t = a + d[k * n + j];
        if (t < d[i * n + j]) d[i * n + j] = t;
      }
    }
  I r = 0;
  for (I i = 0; i < n * n; i++) r += d[i];
  free(d);
  return r;
}
RUN(floyd(300))
