#include "kernel.h"

static I histogram(I n) {
  B *s = malloc(n);
  I x = 42;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    s[i] = x >> 16;
  }
  I c[256] = {0};
  for (I k = 0; k < 8; k++)
    for (I i = 0; i < n; i++) c[s[i]]++;
  I r = 0;
  for (I i = 0; i < 256; i++) r += c[i] * i;
  free(s);
  return r;
}
RUN(histogram(4000000))
