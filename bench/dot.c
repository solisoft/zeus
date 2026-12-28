#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
__attribute__((noinline)) static int64_t dot(const int64_t *a, const int64_t *b, int64_t n) {
  int64_t t = 0;
  for (int64_t i = 0; i < n; i++) t += a[i] * b[i];
  return t;
}
int main(void) {
  int64_t n = 4096, *a = malloc(n * 8), *b = malloc(n * 8), sum = 0;
  for (int64_t i = 0; i < n; i++) { a[i] = i % 7; b[i] = i % 11; }
  for (int64_t r = 0; r < 100000; r++) { a[r % n] = r % 5; sum += dot(a, b, n); }
  printf("%lld\n", (long long)sum);
}
