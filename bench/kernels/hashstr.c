#include "kernel.h"

typedef struct {
  const char *p;
  I n;
  I v;
  uint64_t h;
} E;
static uint64_t H(const char *p, I n) {
  uint64_t h = 1469598103934665603ull;
  for (I i = 0; i < n; i++) h = (h ^ (B)p[i]) * 1099511628211ull;
  return h ^ (h >> 32);
}
static I hashstr(I n) {
  char *s = malloc(n * 8);
  I m = 0, x = 42;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    m += sprintf(s + m, "w%lld ", (long long)(x >> 16) % 5000);
  }
  I cap = 16384, len = 0;
  E *t = calloc(cap, sizeof(E));
  I st = 0;
  I r = 0;
  for (I i = 0; i < m; i++)
    if (s[i] == ' ') {
      const char *p = s + st;
      I l = i - st;
      uint64_t h = H(p, l);
      I q = h & (cap - 1);
      while (t[q].p && !(t[q].h == h && t[q].n == l && !memcmp(t[q].p, p, l))) q = (q + 1) & (cap - 1);
      if (!t[q].p) {
        t[q].p = p;
        t[q].n = l;
        t[q].h = h;
        len++;
      }
      t[q].v++;
      st = i + 1;
    }
  for (I i = 0; i < cap; i++)
    if (t[i].p) r += t[i].v * t[i].n;
  free(s);
  free(t);
  return r * 10000 + len;
}
RUN(hashstr(1000000))
