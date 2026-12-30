#include "kernel.h"

static I collatz(I n) {
  I best = 0, at = 0;
  for (I i = 1; i < n; i++) {
    I x = i, c = 0;
    while (x != 1) {
      x = x % 2 == 0 ? x / 2 : 3 * x + 1;
      c++;
    }
    if (c > best) {
      best = c;
      at = i;
    }
  }
  return at * 1000 + best;
}
RUN(collatz(500000))
