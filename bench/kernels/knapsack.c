#include "kernel.h"

static I knapsack(I items, I cap) {
  I *b = calloc(cap + 1, 8);
  I x = 42;
  for (I i = 0; i < items; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    I w = 1 + (x >> 16) % 100;
    x = (x * 1103515245 + 12345) % 2147483648;
    I v = (x >> 16) % 1000;
    for (I c = cap; c >= w; c--) {
      I t = b[c - w] + v;
      if (t > b[c]) b[c] = t;
    }
  }
  I r = b[cap];
  free(b);
  return r;
}
RUN(knapsack(1000, 20000))
