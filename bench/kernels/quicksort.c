#include "kernel.h"

static void qs(I *a, I lo, I hi) {
  while (lo < hi) {
    I p = a[(lo + hi) / 2], i = lo, j = hi;
    while (i <= j) {
      while (a[i] < p) i++;
      while (a[j] > p) j--;
      if (i <= j) {
        I t = a[i];
        a[i] = a[j];
        a[j] = t;
        i++;
        j--;
      }
    }
    if (j - lo < hi - i) {
      qs(a, lo, j);
      lo = i;
    } else {
      qs(a, i, hi);
      hi = j;
    }
  }
}
static I quicksort(I n) {
  I *a = malloc(n * 8);
  I x = 42;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    a[i] = x;
  }
  qs(a, 0, n - 1);
  I r = 0;
  for (I i = 0; i < n; i += 1000) r = (r * 31 + a[i]) % 1000000007;
  free(a);
  return r;
}
RUN(quicksort(1000000))
