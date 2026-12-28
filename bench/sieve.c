#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
int main(void) {
  int64_t n = 50000000, count = 0;
  char *f = malloc(n + 1);
  memset(f, 1, n + 1);
  for (int64_t i = 2; i <= n; i++)
    if (f[i]) { count++; for (int64_t j = i * i; j <= n; j += i) f[j] = 0; }
  printf("%lld\n", (long long)count);
}
