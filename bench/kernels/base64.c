#include "kernel.h"

static I base64(I n) {
  static const char T[] = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
  B *s = malloc(n), *o = malloc(n / 3 * 4 + 4);
  for (I i = 0; i < n; i++) s[i] = i * 7 + (i >> 8);
  I m = 0;
  for (I i = 0; i + 3 <= n; i += 3) {
    I v = s[i] << 16 | s[i + 1] << 8 | s[i + 2];
    o[m++] = T[v >> 18];
    o[m++] = T[v >> 12 & 63];
    o[m++] = T[v >> 6 & 63];
    o[m++] = T[v & 63];
  }
  I r = 0;
  for (I i = 0; i < m; i++) r += o[i] * (i & 7);
  free(s);
  free(o);
  return r;
}
RUN(base64(9000000))
