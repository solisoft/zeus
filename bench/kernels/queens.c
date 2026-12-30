#include "kernel.h"

static I q(I all, I c, I l, I r) {
  if (c == all) return 1;
  I n = 0, f = all & ~(c | l | r);
  while (f) {
    I b = f & -f;
    f ^= b;
    n += q(all, c | b, (l | b) << 1, (r | b) >> 1);
  }
  return n;
}
static I queens(I n) { return q((1 << n) - 1, 0, 0, 0); }
RUN(queens(11))
