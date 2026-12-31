#include "../kernels/kernel.h"

static I mandel(I w, I h) {
  I r = 0;
  for (I y = 0; y < h; y++)
    for (I x = 0; x < w; x++) {
      F a = (F)x * 3 / w - 2, b = (F)y * 2 / h - 1, u = 0, v = 0;
      I i = 0;
      while (i < 100 && u * u + v * v <= 4) {
        F t = u * u - v * v + a;
        v = 2 * u * v + b;
        u = t;
        i++;
      }
      r += i;
    }
  return r;
}

int main(void) {
  printf("%lld\n", (long long)mandel(1000, 600));
}
