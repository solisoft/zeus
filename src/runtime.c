// The Zeus runtime: arenas, strings, printing and failure. It is compiled with
// every program, so it stays small.
#define _GNU_SOURCE // pthread_getattr_np
#include <errno.h>
#include <math.h>
#include <pthread.h>
#include <setjmp.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#endif

typedef struct { const char *ptr; int64_t len; } ZStr;

typedef struct ZBlock { struct ZBlock *prev; size_t size; } ZBlock;

typedef struct ZArena {
  char *ptr, *end;
  ZBlock *blocks;
  struct ZArena *outer;
  char *limit; // where recursion stops, see `stack_limit`
} ZArena;

typedef struct { char *data; int64_t len, cap; ZArena *arena; } ZArray;

extern const char zs_file[] __attribute__((visibility("hidden")));

// ---- failure ---------------------------------------------------------------

// A library call sets a guard, and a failure jumps back to it: everything the
// call allocated is in arenas, so closing them leaves nothing behind.
typedef struct { jmp_buf jump; ZArena *top; } ZGuard;
static _Thread_local ZGuard *z_guard;
static _Thread_local char z_error[512];
static _Thread_local ZArena *z_top;
void zs_arena_close(ZArena *a);

_Noreturn __attribute__((cold)) static void fail(int32_t line, int32_t col, const char *msg) {
  if (z_guard) {
    snprintf(z_error, sizeof z_error, "%s at %s:%d:%d", msg, zs_file, line, col);
    // Closed here and not after the jump: they are on the stack we leave.
    while (z_top != z_guard->top) zs_arena_close(z_top);
    longjmp(z_guard->jump, 1);
  }
  fflush(stdout);
  fprintf(stderr, "error: %s\n  --> %s:%d:%d\n", msg, zs_file, line, col);
  exit(1);
}

_Noreturn __attribute__((cold)) void zs_fail_index(int64_t i, int64_t len, int32_t line, int32_t col) {
  char m[96];
  snprintf(m, sizeof m, "index %lld is out of bounds (length %lld)", (long long)i, (long long)len);
  fail(line, col, m);
}
_Noreturn __attribute__((cold)) void zs_fail_overflow(int32_t line, int32_t col) {
  fail(line, col, "integer overflow: the result does not fit in an Int");
}
_Noreturn __attribute__((cold)) void zs_fail_zero(int32_t line, int32_t col) { fail(line, col, "division by zero"); }
_Noreturn __attribute__((cold)) void zs_fail_empty(int32_t line, int32_t col) { fail(line, col, "`pop` on an empty array"); }
_Noreturn __attribute__((cold)) void zs_fail_deep(int32_t line, int32_t col) {
  fail(line, col, "too many nested calls: this function calls itself too deeply, or without end");
}
_Noreturn __attribute__((cold)) void zs_fail_assert(int32_t line, int32_t col) { fail(line, col, "assertion failed"); }
_Noreturn __attribute__((cold)) void zs_fail_user(const ZStr *s, int32_t line, int32_t col) {
  char m[400];
  snprintf(m, sizeof m, "%.*s", (int)(s->len < 399 ? s->len : 399), s->ptr);
  fail(line, col, m);
}

// ---- arenas ----------------------------------------------------------------

#define BLOCK (64 * 1024)
#define BLOCK_MAX (8 * 1024 * 1024)

// One block is kept per thread, so an arena in a loop does not call malloc.
static _Thread_local ZBlock *z_spare;

// The lowest address a recursive function may use. Below it there is room for
// the runtime, and for the functions that do not recurse. Each arena carries
// it, so a function reads it where its arena is. NULL checks nothing: the
// caller runs on a stack that is not the thread's own, a coroutine for example.
static char *stack_limit(void) {
  static _Thread_local char *low, *high;
  static _Thread_local int known;
  if (!known) {
    known = 1;
#ifdef __APPLE__
    high = pthread_get_stackaddr_np(pthread_self());
    low = high - pthread_get_stacksize_np(pthread_self());
#else
    pthread_attr_t attr;
    void *start;
    size_t size;
    struct rlimit max;
    if (!pthread_getattr_np(pthread_self(), &attr)) {
      if (!pthread_attr_getstack(&attr, &start, &size)) {
        // The first thread's stack grows up to a limit, and some C libraries
        // give the size it has now.
        if (syscall(SYS_gettid) == getpid() && !getrlimit(RLIMIT_STACK, &max) && max.rlim_cur != RLIM_INFINITY)
          start = (char *)start + size - max.rlim_cur, size = max.rlim_cur;
        low = start;
        high = low + size;
      }
      pthread_attr_destroy(&attr);
    }
#endif
  }
  char *here = __builtin_frame_address(0);
  if (here < low || here >= high) return NULL;
  size_t room = (size_t)(high - low) / 4;
  return low + (room < 128 * 1024 ? room : 128 * 1024);
}

void zs_arena_open(ZArena *a) {
  a->ptr = a->end = NULL;
  a->blocks = NULL;
  a->outer = z_top;
  a->limit = z_top ? z_top->limit : stack_limit();
  z_top = a;
}

void zs_arena_close(ZArena *a) {
  ZBlock *b = a->blocks;
  while (b) {
    ZBlock *prev = b->prev;
    if (b->size == BLOCK && !z_spare) z_spare = b;
    else free(b);
    b = prev;
  }
  z_top = a->outer;
}

__attribute__((noinline, cold)) static void *alloc_slow(ZArena *a, size_t size) {
  size_t want = a->blocks ? a->blocks->size * 2 : BLOCK;
  if (want > BLOCK_MAX) want = BLOCK_MAX;
  if (want < size + sizeof(ZBlock)) want = size + sizeof(ZBlock);
  ZBlock *b;
  if (want == BLOCK && z_spare) {
    b = z_spare;
    z_spare = NULL;
  } else {
    b = malloc(want);
    if (!b) fail(0, 0, "out of memory");
  }
  b->size = want;
  b->prev = a->blocks;
  a->blocks = b;
  a->ptr = (char *)(b + 1) + size;
  a->end = (char *)b + want;
  return b + 1;
}

void *zs_alloc(ZArena *a, int64_t bytes) {
  size_t size = ((size_t)bytes + 15) & ~(size_t)15;
  if ((size_t)(a->end - a->ptr) >= size && a->ptr) {
    void *p = a->ptr;
    a->ptr += size;
    return p;
  }
  return alloc_slow(a, size);
}

ZArray *zs_array_new(ZArena *a, int64_t n, int64_t elem, int32_t line, int32_t col) {
  int64_t bytes;
  if (n < 0) fail(line, col, "an array cannot have a negative length");
  if (__builtin_mul_overflow(n, elem, &bytes) || bytes > INT64_MAX / 2) fail(line, col, "this array is too large");
  ZArray *x = zs_alloc(a, sizeof *x);
  x->data = zs_alloc(a, bytes);
  x->len = x->cap = n;
  x->arena = a;
  return x;
}

void zs_array_grow(ZArray *x, int64_t elem) {
  ZArena *a = x->arena;
  int64_t cap = x->cap < 4 ? 8 : x->cap * 2;
  size_t old = ((size_t)(x->cap * elem) + 15) & ~(size_t)15;
  size_t new = ((size_t)(cap * elem) + 15) & ~(size_t)15;
  if (x->data + old == a->ptr && (size_t)(a->end - x->data) >= new) {
    a->ptr = x->data + new; // The last thing allocated grows where it is.
  } else {
    char *p = zs_alloc(a, (int64_t)new);
    memcpy(p, x->data, (size_t)(x->len * elem));
    x->data = p;
  }
  x->cap = cap;
}

// ---- strings ---------------------------------------------------------------

void zs_concat(ZStr *out, ZArena *a, const ZStr *parts, int64_t n) {
  int64_t len = 0;
  for (int64_t i = 0; i < n; i++) len += parts[i].len;
  char *p = zs_alloc(a, len), *w = p;
  for (int64_t i = 0; i < n; i++) {
    memcpy(w, parts[i].ptr, (size_t)parts[i].len);
    w += parts[i].len;
  }
  *out = (ZStr){p, len};
}

int32_t zs_str_cmp(const ZStr *a, const ZStr *b) {
  int64_t n = a->len < b->len ? a->len : b->len;
  int c = memcmp(a->ptr, b->ptr, (size_t)n);
  return c ? c : (a->len > b->len) - (a->len < b->len);
}

int64_t zs_str_chars(const ZStr *s) {
  int64_t n = 0;
  for (int64_t i = 0; i < s->len; i++) n += (s->ptr[i] & 0xC0) != 0x80;
  return n;
}

void zs_str_slice(ZStr *out, const ZStr *s, int64_t from, int64_t count, int32_t line, int32_t col) {
  if (from < 0 || from > s->len) zs_fail_index(from, s->len, line, col);
  if (count < 0) fail(line, col, "`byteslice` needs a count of 0 or more");
  int64_t left = s->len - from;
  *out = (ZStr){s->ptr + from, count < left ? count : left};
}

ZArray *zs_str_bytes(ZArena *a, const ZStr *s) {
  ZArray *x = zs_array_new(a, s->len, 1, 0, 0);
  memcpy(x->data, s->ptr, (size_t)s->len);
  return x;
}

void zs_bytes_str(ZStr *out, ZArena *a, const ZArray *x) {
  char *p = zs_alloc(a, x->len);
  memcpy(p, x->data, (size_t)x->len);
  *out = (ZStr){p, x->len};
}

// The shortest digits that read back as the same number, never with an
// exponent: what Soli prints.
static int fmt_float(char *out, double v) {
  if (isnan(v)) return sprintf(out, "NaN");
  if (isinf(v)) return sprintf(out, v < 0 ? "-inf" : "inf");
  if (v == trunc(v) && fabs(v) < 1e15) return sprintf(out, "%.0f", v);
  char e[40];
  for (int p = 0; p < 17; p++) {
    snprintf(e, sizeof e, "%.*e", p, v);
    if (strtod(e, NULL) == v) break;
  }
  char digits[24], *w = out;
  int n = 0, exp = atoi(strchr(e, 'e') + 1);
  for (char *c = e; *c != 'e'; c++) if (*c >= '0' && *c <= '9') digits[n++] = *c;
  if (v < 0) *w++ = '-';
  if (exp < 0) {
    *w++ = '0';
    *w++ = '.';
    for (int i = -1; i > exp; i--) *w++ = '0';
    for (int i = 0; i < n; i++) *w++ = digits[i];
  } else {
    for (int i = 0; i < n || i <= exp; i++) {
      if (i == exp + 1) *w++ = '.';
      *w++ = i < n ? digits[i] : '0';
    }
  }
  return (int)(w - out);
}

static ZStr copy(ZArena *a, const char *s, int n) {
  char *p = zs_alloc(a, n);
  memcpy(p, s, (size_t)n);
  return (ZStr){p, n};
}
// Writes `v` so that it ends at `end`, and returns where it starts.
static char *fmt_int(char *end, int64_t v) {
  uint64_t u = v < 0 ? 0 - (uint64_t)v : (uint64_t)v;
  do *--end = (char)('0' + u % 10); while (u /= 10);
  if (v < 0) *--end = '-';
  return end;
}
void zs_int_str(ZStr *out, ZArena *a, int64_t v) {
  char b[24], *p = fmt_int(b + 24, v);
  *out = copy(a, p, (int)(b + 24 - p));
}
void zs_float_str(ZStr *out, ZArena *a, double v) {
  char b[400];
  *out = copy(a, b, fmt_float(b, v));
}

// ---- output, time ----------------------------------------------------------

void zs_print_str(const ZStr *s) { fwrite(s->ptr, 1, (size_t)s->len, stdout); }
void zs_print_int(int64_t v) {
  char b[24], *p = fmt_int(b + 24, v);
  fwrite(p, 1, (size_t)(b + 24 - p), stdout);
}
void zs_print_float(double v) {
  char b[400];
  fwrite(b, 1, (size_t)fmt_float(b, v), stdout);
}
void zs_print_char(int32_t c) { putchar(c); }

double zs_clock(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

#ifndef ZS_LIB
void zs_main(ZArena *a);
int main(void) {
  ZArena a;
  zs_arena_open(&a);
  zs_main(&a);
  zs_arena_close(&a);
  return fflush(stdout) ? 1 : 0;
}
#endif
