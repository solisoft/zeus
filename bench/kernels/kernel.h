// What the C side of each kernel uses. A program prints its answer, then the
// best time of seven, in milliseconds, as the Zeus side does.
#include <math.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
typedef int64_t I;
typedef double F;
typedef uint8_t B;
static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return t.tv_sec + t.tv_nsec * 1e-9;
}
#define RUN(call)                                                                                                      \
  int main(void) {                                                                                                     \
    double best = 1e9;                                                                                                 \
    I r = 0;                                                                                                           \
    for (int k = 0; k < 7; k++) {                                                                                      \
      double t = now();                                                                                                \
      r = call;                                                                                                        \
      t = now() - t;                                                                                                   \
      if (t < best) best = t;                                                                                          \
    }                                                                                                                  \
    printf("%lld\n%.3f\n", (long long)r, best * 1000);                                                                 \
  }
