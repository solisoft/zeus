#include "kernel.h"

static I life(I n, I g) {
  B *a = calloc(n * n, 1), *b = calloc(n * n, 1);
  I x = 42;
  for (I i = 0; i < n * n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    a[i] = (x >> 16) & 1;
  }
  for (I k = 0; k < g; k++) {
    for (I y = 1; y < n - 1; y++)
      for (I x = 1; x < n - 1; x++) {
        I at = y * n + x;
        I c = a[at - n - 1] + a[at - n] + a[at - n + 1] + a[at - 1] + a[at + 1] + a[at + n - 1] + a[at + n] +
              a[at + n + 1];
        b[at] = c == 3 || (c == 2 && a[at]);
      }
    B *t = a;
    a = b;
    b = t;
  }
  I r = 0;
  for (I i = 0; i < n * n; i++) r += a[i];
  free(a);
  free(b);
  return r;
}
RUN(life(1000, 20))
