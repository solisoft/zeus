#include "kernel.h"

static I edit(I n) {
  char *a = malloc(n), *b = malloc(n);
  I x = 42;
  for (I i = 0; i < n; i++) {
    x = (x * 1103515245 + 12345) % 2147483648;
    a[i] = 'a' + x / 65536 % 4;
    x = (x * 1103515245 + 12345) % 2147483648;
    b[i] = 'a' + x / 65536 % 4;
  }
  I *row = malloc((n + 1) * 8);
  for (I j = 0; j <= n; j++) row[j] = j;
  for (I i = 1; i <= n; i++) {
    I diag = row[0];
    row[0] = i;
    for (I j = 1; j <= n; j++) {
      I up = row[j];
      I best = diag + (a[i - 1] != b[j - 1]);
      if (up + 1 < best) best = up + 1;
      if (row[j - 1] + 1 < best) best = row[j - 1] + 1;
      row[j] = best;
      diag = up;
    }
  }
  I r = row[n];
  free(a);
  free(b);
  free(row);
  return r;
}
RUN(edit(3000))
