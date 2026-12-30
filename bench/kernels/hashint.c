#include "kernel.h"

typedef struct {
  I k, v;
} E;
static I hashint(I n) {
  I cap = 1024, len = 0;
  E *t = malloc(cap * sizeof(E));
  for (I i = 0; i < cap; i++) t[i].k = -1;
  I x = 42;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    I k = x >> 9;
    if (len * 2 >= cap) {
      I nc = cap * 2;
      E *u = malloc(nc * sizeof(E));
      for (I j = 0; j < nc; j++) u[j].k = -1;
      for (I j = 0; j < cap; j++)
        if (t[j].k >= 0) {
          uint64_t h = (uint64_t)t[j].k * 0x9E3779B97F4A7C15ull;
          h ^= h >> 32;
          I p = h & (nc - 1);
          while (u[p].k >= 0) p = (p + 1) & (nc - 1);
          u[p] = t[j];
        }
      free(t);
      t = u;
      cap = nc;
    }
    uint64_t h = (uint64_t)k * 0x9E3779B97F4A7C15ull;
    h ^= h >> 32;
    I p = h & (cap - 1);
    while (t[p].k >= 0 && t[p].k != k) p = (p + 1) & (cap - 1);
    if (t[p].k < 0) {
      t[p].k = k;
      t[p].v = 0;
      len++;
    }
    t[p].v += i & 3;
  }
  I r = len;
  for (I i = 0; i < cap; i++)
    if (t[i].k >= 0) r += t[i].v * (t[i].k & 15);
  free(t);
  return r;
}
RUN(hashint(2000000))
