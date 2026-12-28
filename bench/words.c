#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
typedef struct { const char *p; int64_t n; } S;
static int64_t number(S s) {
  int64_t n = 0;
  for (int64_t i = 0; i < s.n; i++) { int c = (unsigned char)s.p[i]; if (c < 48 || c > 57) return 0; n = n * 10 + c - 48; }
  return n;
}
int main(void) {
  int64_t total = 0;
  for (int64_t i = 0; i < 3000000; i++) {
    char *line = malloc(64);
    int64_t len = sprintf(line, "id %lld qty %lld ok", (long long)i, (long long)(i % 97));
    int64_t cap = 8, n = 0, start = 0;
    S *w = malloc(cap * sizeof *w);
    for (int64_t k = 0; k <= len; k++)
      if (k == len || line[k] == ' ') {
        if (n == cap) w = realloc(w, (cap *= 2) * sizeof *w);
        w[n++] = (S){line + start, k - start};
        start = k + 1;
      }
    for (int64_t k = 0; k < n; k++) total += number(w[k]);
    free(w); free(line);
  }
  printf("%lld\n", (long long)total);
}
