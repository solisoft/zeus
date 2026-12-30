#include "kernel.h"

typedef struct {
  I key, left, right;
} N;
static I tree(I n) {
  N *t = malloc(n * sizeof(N));
  I len = 0, x = 42, r = 0;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    I k = x >> 4;
    I at = 0;
    N v = {k, -1, -1};
    if (!len) {
      t[len++] = v;
      continue;
    }
    for (;;) {
      if (k < t[at].key) {
        if (t[at].left < 0) {
          t[at].left = len;
          t[len++] = v;
          break;
        }
        at = t[at].left;
      } else if (k > t[at].key) {
        if (t[at].right < 0) {
          t[at].right = len;
          t[len++] = v;
          break;
        }
        at = t[at].right;
      } else break;
      r++;
    }
  }
  free(t);
  return r * 10 + len % 10;
}
RUN(tree(300000))
