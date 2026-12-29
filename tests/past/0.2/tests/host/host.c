// Calls the library that Zeus built from examples/stats.zs.
#include <assert.h>
#include <math.h>
#include <stdio.h>
#include <string.h>
#include "stats.h"
#if defined(__GLIBC__)
#include <malloc.h>
static size_t in_use(void) { return mallinfo2().uordblks + mallinfo2().hblkhd; }
#elif defined(__APPLE__)
#include <malloc/malloc.h>
static size_t in_use(void) {
  malloc_statistics_t s;
  malloc_zone_statistics(NULL, &s);
  return s.size_in_use;
}
#else
static size_t in_use(void) { return 0; } // this C library does not say
#endif

int main(void) {
  double xs[] = {2, 4, 4, 4, 5, 5, 7, 9}, out[2];
  uint8_t ok = 0;
  assert(stats_summary(xs, 8, out, 2, &ok) == 0 && ok == 1);
  assert(out[0] == 5.0 && out[1] == 2.0);
  assert(stats_summary(NULL, 0, out, 2, &ok) == 0 && ok == 0);

  // A bad index in the library is an error here, not a crash.
  assert(stats_summary(xs, 8, out, 1, &ok) == 1);
  assert(strstr(stats_error(), "index 1 is out of bounds (length 1)"));

  int64_t counts[256] = {0};
  assert(stats_histogram((uint8_t *)"banana", 6, counts, 256) == 0);
  assert(counts['a'] == 3 && counts['n'] == 2 && counts['b'] == 1);

  char *s;
  int64_t len;
  assert(stats_shout("zeus ", 5, 2, &s, &len) == 0);
  assert(len == 11 && strcmp(s, "ZEUS ZEUS !") == 0);
  stats_free(s);

  uint8_t b;
  assert(stats_flip(1, 7, &b) == 0 && b == 255);
  assert(stats_flip(0, 200, &b) == 0 && b == 200);

  // 20 000 calls that fail with 800 kB allocated each: nothing may stay behind.
  int64_t r;
  assert(stats_checked_div(84, 2, &r) == 0 && r == 42);
  size_t before = in_use();
  for (int i = 0; i < 20000; i++) assert(stats_checked_div(1, 0, &r) == 1);
  size_t after = in_use();
  assert(strstr(stats_error(), "division by zero"));
  assert(after <= before + 200000);
  puts("host ok");
}
