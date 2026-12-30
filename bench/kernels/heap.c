#include "kernel.h"

typedef struct {
  F key;
  I id;
} N;
static I heap(I n) {
  N *h = malloc((n + 1) * sizeof(N));
  I len = 0, x = 42, r = 0;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    N v = {(F)x, i};
    I c = len++;
    while (c > 0) {
      I p = (c - 1) / 2;
      if (h[p].key <= v.key) break;
      h[c] = h[p];
      c = p;
    }
    h[c] = v;
  }
  while (len > 0) {
    N top = h[0];
    r = (r * 31 + top.id) % 1000000007;
    N v = h[--len];
    I c = 0;
    for (;;) {
      I k = 2 * c + 1;
      if (k >= len) break;
      if (k + 1 < len && h[k + 1].key < h[k].key) k++;
      if (h[k].key >= v.key) break;
      h[c] = h[k];
      c = k;
    }
    if (len > 0) h[c] = v;
  }
  free(h);
  return r;
}
RUN(heap(500000))
