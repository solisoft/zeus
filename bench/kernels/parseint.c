#include "kernel.h"

static I parseint(I n) {
  char *s = malloc(n * 12);
  I m = 0, x = 42;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    I v = x;
    char t[12];
    I k = 0;
    do {
      t[k++] = '0' + v % 10;
      v /= 10;
    } while (v);
    while (k) s[m++] = t[--k];
    s[m++] = '\n';
  }
  I r = 0, v = 0;
  for (I i = 0; i < m; i++) {
    I c = (B)s[i];
    if (c == 10) {
      r ^= v;
      v = 0;
    } else v = v * 10 + c - 48;
  }
  free(s);
  return r;
}
RUN(parseint(1000000))
