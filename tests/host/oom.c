// A library that runs out of memory must leave nothing half done for the next
// call on the same thread. This makes each allocation of a call fail in turn,
// then uses the library again. The library is built with malloc and free
// replaced by the two functions below.
#include <assert.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "oom.h"

static long calls, fail_at = -1, live;
void *test_malloc(size_t n) {
  if (++calls == fail_at) return NULL;
  void *p = malloc(n);
  if (p) memset(p, 0xA5, n), live++;
  return p;
}
void test_free(void *p) {
  if (p) live--;
  free(p);
}

static char *want;
static void good(void) {
  char *s = NULL;
  int64_t len = 0, seen[1] = {0};
  assert(oom_work(5, seen, 1, &s, &len) == 0);
  assert(seen[0] == 5 && (size_t)len == strlen(s));
  if (!want) want = strdup(s);
  assert(strcmp(s, want) == 0);
  oom_free(s);
}

int main(void) {
  good();
  long kept = live; // the block that a thread keeps for its next arena
  assert(kept <= 1);
  calls = 0;
  good();
  long count = calls;
  assert(count > 10);
  for (long n = 1; n <= count; n++) {
    char *s = (char *)1;
    int64_t len = -1, seen[1] = {0};
    calls = 0, fail_at = n;
    assert(oom_work(5, seen, 1, &s, &len) == 1);
    fail_at = -1;
    assert(s == (char *)1 && len == -1);
    assert(strstr(oom_error(), "out of memory"));
    assert(live <= 1);
    good();
    good();
    assert(live <= 1);
  }
  // A function that catches the error goes on, and answers.
  for (long n = 1, all = 1; all; n++) {
    int64_t lost = -1;
    calls = 0, fail_at = n;
    int bad = oom_careful(5, &lost);
    all = calls >= n;
    fail_at = -1;
    if (bad) assert(n <= 2 && strstr(oom_error(), "out of memory")); // before the loop
    else assert(lost == all);
    assert(live <= 1);
    good();
  }
  // The copy of an array for the caller is the last allocation.
  long fails = 0;
  for (int bad = 1; bad; ) {
    int64_t *xs = NULL, len = -1;
    calls = 0, fail_at = ++fails;
    bad = oom_squares(100000, &xs, &len);
    assert(bad ? !xs && len == -1 : len == 100000 && xs[99999] == 99999LL * 99999);
    oom_free(xs);
    assert(live <= 1);
  }
  assert(fails > 3);
  printf("%ld allocations failed in turn\n", count);
}
