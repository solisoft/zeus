// The Zeus runtime: arenas, strings, printing and failure. It is part of every
// program, so it stays small.
#define _GNU_SOURCE // pthread_getattr_np
#include <errno.h>
#include <math.h>
#include <pthread.h>
#ifdef __linux__
#include <sys/mman.h>
#endif
#include <sched.h>
#include <signal.h>
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/resource.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#else
#include <sys/random.h> // getentropy
#endif

#include "runtime.h"

// The files of the program, and how many lines come before each: a line number
// counts from the first line of the first file. A null name ends the table.
typedef struct { const char *name; int32_t before; } ZFile;
extern const ZFile zs_files[] __attribute__((visibility("hidden")));

// ---- failure ---------------------------------------------------------------

_Thread_local ZGuard *z_guard;
_Thread_local char z_error[512];
_Thread_local ZArena *z_top;
// In a parallel loop, a failure is not reported before all the turns end. Its
// place goes there, and only the message in `z_error`.
static _Thread_local int32_t *z_place;

_Noreturn __attribute__((cold)) void zs_fail(int32_t line, int32_t col, const char *msg) {
  if (z_place) {
    snprintf(z_error, sizeof z_error, "%s", msg);
    z_place[0] = line;
    z_place[1] = col;
    while (z_top != z_guard->top) zs_arena_close(z_top);
    longjmp(z_guard->jump, 1);
  }
  const ZFile *file = zs_files;
  while (file[1].name && line > file[1].before) file++;
  line -= file->before;
  if (z_guard) {
    snprintf(z_error, sizeof z_error, "%s at %s:%d:%d", msg, file->name, line, col);
    // Closed here and not after the jump: they are on the stack we leave.
    while (z_top != z_guard->top) zs_arena_close(z_top);
    longjmp(z_guard->jump, 1);
  }
  fflush(stdout);
  fprintf(stderr, "error: %s\n  --> %s:%d:%d\n", msg, file->name, line, col);
  exit(1);
}

_Noreturn __attribute__((cold)) void zs_fail_index(int64_t i, int64_t len, int32_t line, int32_t col) {
  char m[96];
  snprintf(m, sizeof m, "index %lld is out of bounds (length %lld)", (long long)i, (long long)len);
  zs_fail(line, col, m);
}
_Noreturn __attribute__((cold)) void zs_fail_overflow(int32_t line, int32_t col) {
  zs_fail(line, col, "integer overflow: the result does not fit in an Int");
}
_Noreturn __attribute__((cold)) void zs_fail_zero(int32_t line, int32_t col) { zs_fail(line, col, "division by zero"); }
_Noreturn __attribute__((cold)) void zs_fail_empty(int32_t line, int32_t col) { zs_fail(line, col, "`pop` on an empty array"); }
_Noreturn __attribute__((cold)) void zs_fail_deep(int32_t line, int32_t col) {
  zs_fail(line, col, "too many nested calls: this function calls itself too deeply, or without end");
}
_Noreturn __attribute__((cold)) void zs_fail_assert(int32_t line, int32_t col) { zs_fail(line, col, "assertion failed"); }
_Noreturn __attribute__((cold)) void zs_fail_key_int(int64_t key, int32_t line, int32_t col) {
  char m[64];
  snprintf(m, sizeof m, "the key %lld is not in the hash", (long long)key);
  zs_fail(line, col, m);
}
_Noreturn __attribute__((cold)) void zs_fail_key_str(const ZStr *key, int32_t line, int32_t col) {
  char m[128];
  int long_one = key->len > 60;
  snprintf(m, sizeof m, "the key \"%.*s%s\" is not in the hash", (int)(long_one ? 60 : key->len), key->ptr, long_one ? "…" : "");
  zs_fail(line, col, m);
}
_Noreturn __attribute__((cold)) void zs_fail_walk(int32_t line, int32_t col) {
  zs_fail(line, col, "a key was added to the hash during a loop over it");
}
_Noreturn __attribute__((cold)) void zs_fail_user(const ZStr *s, int32_t line, int32_t col) {
  char m[400];
  snprintf(m, sizeof m, "%.*s", (int)(s->len < 399 ? s->len : 399), s->ptr);
  zs_fail(line, col, m);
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

// New memory, or an error. The system gives it one page of 4 KB at a time, on
// the first write to each, which can take longer than filling it: for a large
// block, ask for pages of 2 MB. It is a wish, and the memory is as good without.
void *zs_memory(size_t size) {
  char *p = malloc(size);
  if (!p) zs_fail(0, 0, "out of memory");
#ifdef __linux__
  size_t huge = 2 << 20;
  if (size >= 2 * huge) {
    size_t skip = -(uintptr_t)p % huge;
    madvise(p + skip, (size - skip) / huge * huge, MADV_HUGEPAGE);
  }
#endif
  return p;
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
    b = zs_memory(want);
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
  if (n < 0) zs_fail(line, col, "an array cannot have a negative length");
  if (__builtin_mul_overflow(n, elem, &bytes) || bytes > INT64_MAX / 2) zs_fail(line, col, "this array is too large");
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

// ---- sorting ---------------------------------------------------------------

// Every key becomes a number that sorts like it, with the place it comes from.
typedef struct { uint64_t key; int64_t at; } ZKey;
enum { KEY_INT, KEY_FLOAT, KEY_FLOAT32, KEY_BYTE, KEY_STR };

static uint64_t float_key(double x) {
  if (x != x) return UINT64_MAX; // not a number: after all the others
  x += 0.0;                      // -0.0 and 0.0 are equal
  uint64_t bits;
  memcpy(&bits, &x, 8);
  return bits >> 63 ? ~bits : bits | 1ull << 63;
}
static void read_keys(ZKey *out, const char *data, int64_t n, int kind) {
  for (int64_t i = 0; i < n; i++) {
    out[i].at = i;
    switch (kind) {
      case KEY_INT: out[i].key = (uint64_t)((const int64_t *)data)[i] ^ 1ull << 63; break;
      case KEY_FLOAT: out[i].key = float_key(((const double *)data)[i]); break;
      case KEY_FLOAT32: out[i].key = float_key((double)((const float *)data)[i]); break;
      case KEY_BYTE: out[i].key = ((const uint8_t *)data)[i]; break;
      default: out[i].key = 0; // see `sort_texts`
    }
  }
}

// Equal keys keep their order in both sorts, which return the buffer, `x` or
// `y`, that has the result. This one compares.
static ZKey *merge_sort(ZKey *x, ZKey *y, int64_t n) {
  enum { RUN = 16 };
  for (int64_t from = 0; from < n; from += RUN) {
    int64_t to = from + RUN < n ? from + RUN : n;
    for (int64_t i = from + 1; i < to; i++) {
      ZKey k = x[i];
      int64_t j = i;
      for (; j > from && k.key < x[j - 1].key; j--) x[j] = x[j - 1];
      x[j] = k;
    }
  }
  for (int64_t width = RUN; width < n; width *= 2) {
    for (int64_t from = 0; from < n; from += 2 * width) {
      int64_t mid = from + width < n ? from + width : n, to = mid + width < n ? mid + width : n;
      int64_t i = from, j = mid, k = from;
      while (i < mid && j < to) {
        int right = x[j].key < x[i].key;
        y[k++] = right ? x[j] : x[i];
        j += right;
        i += !right;
      }
      memcpy(y + k, x + i, (size_t)(mid - i) * sizeof *x);
      memcpy(y + k + (mid - i), x + j, (size_t)(to - j) * sizeof *x);
    }
    ZKey *t = x;
    x = y;
    y = t;
  }
  return x;
}
// This one puts the keys in 256 boxes by each of their bytes, from the last. A
// byte that all the keys share costs nothing, so small numbers are quick.
static ZKey *radix_sort(ZKey *x, ZKey *y, int64_t n) {
  int64_t boxes[8][256] = {{0}};
  for (int64_t i = 0; i < n; i++)
    for (int b = 0; b < 8; b++) boxes[b][x[i].key >> 8 * b & 255]++;
  for (int b = 0; b < 8; b++) {
    int64_t *box = boxes[b], next = 0;
    if (box[x[0].key >> 8 * b & 255] == n) continue;
    for (int i = 0; i < 256; i++) {
      int64_t count = box[i];
      box[i] = next;
      next += count;
    }
    for (int64_t i = 0; i < n; i++) y[box[x[i].key >> 8 * b & 255]++] = x[i];
    ZKey *t = x;
    x = y;
    y = t;
  }
  return x;
}
static void sort_keys(ZKey *x, ZKey *other, int64_t n) {
  int64_t i = 1;
  while (i < n && x[i - 1].key <= x[i].key) i++;
  if (i >= n) return;
  ZKey *r = n < 256 ? merge_sort(x, other, n) : radix_sort(x, other, n);
  if (r != x) memcpy(x, r, (size_t)n * sizeof *x);
}

// Texts that share their first `skip` bytes: by the 8 next ones, then each
// group that still agrees by the 8 after. So a text is read 8 bytes at a time
// and only as far as it has to be, however long the start they all share.
static void sort_texts(ZKey *x, ZKey *other, int64_t n, const ZStr *texts, int64_t skip) {
  while (n > 1) {
    int more = 0;
    for (int64_t i = 0; i < n; i++) {
      const ZStr *s = texts + x[i].at;
      int64_t left = s->len - skip;
      unsigned char b[8] = {0};
      if (left > 0) memcpy(b, s->ptr + skip, left < 8 ? (size_t)left : 8);
      uint64_t key = 0;
      for (int k = 0; k < 8; k++) key = key << 8 | b[k];
      x[i].key = key;
      more |= left > 0;
    }
    if (!more) { // the same bytes, but for zeros at the end
      for (int64_t i = 0; i < n; i++) x[i].key = (uint64_t)texts[x[i].at].len;
      sort_keys(x, other, n);
      return;
    }
    sort_keys(x, other, n);
    // The largest group is for the next turn of this loop, the others for a
    // call, so the calls are never deep.
    int64_t big = 0, size = 0;
    for (int64_t from = 0, to; from < n; from = to) {
      for (to = from + 1; to < n && x[to].key == x[from].key;) to++;
      int64_t next = to - from;
      if (next > size) {
        if (size > 1) sort_texts(x + big, other + big, size, texts, skip + 8);
        big = from;
        size = next;
      } else if (next > 1) {
        sort_texts(x + from, other + from, next, texts, skip + 8);
      }
    }
    x += big;
    other += big;
    n = size;
    skip += 8;
  }
}

// The items of `x` in a new array, in the order of their keys.
ZArray *zs_sort(ZArena *a, ZArray *x, int64_t size, ZArray *keys, int32_t kind) {
  int64_t n = x->len < keys->len ? x->len : keys->len;
  ZArray *out = zs_array_new(a, n, size, 0, 0);
  if (n == 0) return out;
  ZArena work;
  zs_arena_open(&work);
  ZKey *k = zs_alloc(&work, n * (int64_t)sizeof *k);
  read_keys(k, keys->data, n, kind);
  ZKey *other = zs_alloc(&work, n * (int64_t)sizeof *k);
  if (kind == KEY_STR) sort_texts(k, other, n, (const ZStr *)keys->data, 0);
  else sort_keys(k, other, n);
  switch (size) { // a copy of a known size is one instruction
    case 1: for (int64_t i = 0; i < n; i++) out->data[i] = x->data[k[i].at]; break;
    case 8: for (int64_t i = 0; i < n; i++) memcpy(out->data + i * 8, x->data + k[i].at * 8, 8); break;
    case 16: for (int64_t i = 0; i < n; i++) memcpy(out->data + i * 16, x->data + k[i].at * 16, 16); break;
    default: for (int64_t i = 0; i < n; i++) memcpy(out->data + i * size, x->data + k[i].at * size, (size_t)size);
  }
  zs_arena_close(&work);
  return out;
}

// ---- parallel loops --------------------------------------------------------

// The turns go to the threads in parts, in order. The threads live as long as
// the loop: a library can be unloaded, and a process can fork.
typedef void ZTurns(void **env, ZArena *arena, int64_t first, int64_t last);
typedef struct {
  ZTurns *run;
  void **env;
  int64_t from;
  uint64_t turns, size;  // of the loop, and of a part
  _Atomic uint64_t next; // the first part that nobody took
  _Atomic uint64_t end;  // the first part that failed, or the number of parts
  pthread_mutex_t lock;
  char error[512];
  int32_t place[2];
} ZLoop;

// A loop inside a parallel one runs on the core of its turn.
static _Thread_local int z_inside;

static void run_turns(ZTurns *run, void **env, int64_t from, uint64_t first, uint64_t count) {
  ZArena a;
  zs_arena_open(&a);
  first += (uint64_t)from;
  run(env, &a, (int64_t)first, (int64_t)(first + count - 1));
  zs_arena_close(&a);
}

// Every part before one that failed runs to its end, so the error is always the
// first one, the same as without `parallel`.
static void take_parts(ZLoop *l) {
  ZGuard guard = {.top = z_top}, *outer = z_guard;
  int32_t place[2], *before = z_place;
  z_guard = &guard;
  z_place = place;
  z_inside = 1;
  for (;;) {
    uint64_t part = atomic_fetch_add(&l->next, 1);
    if (part >= atomic_load(&l->end)) break;
    if (!setjmp(guard.jump)) {
      uint64_t first = part * l->size, left = l->turns - first;
      run_turns(l->run, l->env, l->from, first, left < l->size ? left : l->size);
    } else {
      pthread_mutex_lock(&l->lock);
      if (part < atomic_load(&l->end)) {
        atomic_store(&l->end, part);
        memcpy(l->error, z_error, sizeof l->error);
        memcpy(l->place, place, sizeof place);
      }
      pthread_mutex_unlock(&l->lock);
    }
  }
  z_inside = 0;
  z_place = before;
  z_guard = outer;
}
static void *worker(void *loop) {
  take_parts(loop);
  free(z_spare);
  z_spare = NULL;
  return NULL;
}

enum { CORES = 256 };
static int cores(void) {
  static _Atomic int known;
  int n = atomic_load(&known);
  if (n) return n;
  const char *asked = getenv("ZEUS_THREADS");
  n = asked ? atoi(asked) : 0;
#ifdef __linux__
  cpu_set_t set;
  if (n < 1 && !sched_getaffinity(0, sizeof set, &set)) n = CPU_COUNT(&set);
#endif
  if (n < 1) n = (int)sysconf(_SC_NPROCESSORS_ONLN);
  n = n < 1 ? 1 : n > CORES ? CORES : n;
  atomic_store(&known, n);
  return n;
}
static int64_t nanoseconds(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}

// What a turn writes must not be in what another one reads.
_Bool zs_overlap(const ZArray *a, const ZArray *b, int64_t size) {
  uintptr_t x = (uintptr_t)a->data, y = (uintptr_t)b->data;
  return a == b || (a->len && b->len && x < y + (uintptr_t)(b->len * size) && y < x + (uintptr_t)(a->len * size));
}

void zs_parallel(ZTurns *run, void **env, int64_t from, int64_t to, int32_t inclusive) {
  if (inclusive ? to < from : to <= from) return;
  uint64_t turns = (uint64_t)to - (uint64_t)from + (uint64_t)inclusive, first = 0;
  int threads = z_inside ? 1 : cores();
  if ((uint64_t)threads > turns) threads = (int)turns;
  // Starting the threads takes about as long as 0.1 ms of work. When there are
  // many turns, the time of the first ones tells whether it is worth it.
  if (threads > 1 && turns >= 1024) {
    int64_t start = nanoseconds();
    first = turns / 1024;
    run_turns(run, env, from, 0, first);
    if ((nanoseconds() - start) * 1024 < 200000) threads = 1;
  }
  if (threads == 1) return run_turns(run, env, from, first, turns - first);

  ZLoop l = {.run = run, .env = env, .from = (int64_t)((uint64_t)from + first), .turns = turns - first};
  uint64_t parts = (uint64_t)threads * 32;
  l.size = l.turns / parts + (l.turns % parts != 0);
  atomic_store(&l.end, (l.turns - 1) / l.size + 1);
  pthread_mutex_init(&l.lock, NULL);
  // Like the first thread: as much room to recurse, and no less.
  pthread_attr_t attr;
  struct rlimit stack;
  size_t room = 8 << 20;
  if (!getrlimit(RLIMIT_STACK, &stack) && stack.rlim_cur != RLIM_INFINITY && stack.rlim_cur > room) room = stack.rlim_cur;
  pthread_attr_init(&attr);
  pthread_attr_setstacksize(&attr, room);
  // A signal is for the threads of the host.
  sigset_t all, mask;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &mask);
  pthread_t others[CORES];
  int started = 0;
  while (started < threads - 1 && !pthread_create(&others[started], &attr, worker, &l)) started++;
  pthread_sigmask(SIG_SETMASK, &mask, NULL);
  pthread_attr_destroy(&attr);
  take_parts(&l);
  while (started > 0) pthread_join(others[--started], NULL);
  pthread_mutex_destroy(&l.lock);
  if (atomic_load(&l.end) != (l.turns - 1) / l.size + 1) {
    char error[sizeof l.error];
    memcpy(error, l.error, sizeof error);
    zs_fail(l.place[0], l.place[1], error);
  }
}

// ---- hashes ----------------------------------------------------------------

// The start of each pair, whatever its value. A mark of 0 is a deleted pair;
// the others are hashes, made odd.
typedef struct { uint64_t mark; int64_t key; } IntEntry;
typedef struct { uint64_t mark; ZStr key; } StrEntry;

#define K0 0xa0761d6478bd642fu
#define K1 0xe7037ed1a0b428dbu

static uint64_t mix(uint64_t a, uint64_t b) {
  unsigned __int128 r = (unsigned __int128)a * b;
  return (uint64_t)r ^ (uint64_t)(r >> 64);
}
static uint64_t read8(const char *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static uint64_t read4(const char *p) { uint32_t v; memcpy(&v, p, 4); return v; }

// Different in each process, so nobody can prepare keys that all collide. The
// first hash sets it; a thread that comes second takes the same one.
static uint64_t kept_seed;
static uint64_t seed(void) { return __atomic_load_n(&kept_seed, __ATOMIC_RELAXED); }
__attribute__((noinline, cold)) static void set_seed(void) {
  uint64_t s, none = 0;
  if (getentropy(&s, sizeof s)) s = (uint64_t)time(NULL) ^ (uint64_t)(uintptr_t)&none;
  __atomic_compare_exchange_n(&kept_seed, &none, s | 1, 0, __ATOMIC_RELAXED, __ATOMIC_RELAXED);
}
static uint64_t hash_int(int64_t key) { return mix((uint64_t)key ^ K0, seed() ^ K1) | 1; }
static uint64_t hash_str(const ZStr *s) { // after wyhash
  const char *p = s->ptr;
  uint64_t n = (uint64_t)s->len, a = 0, b = 0, h = seed();
  if (n <= 16) {
    if (n >= 4) {
      uint64_t half = (n >> 3) << 2;
      a = read4(p) << 32 | read4(p + half);
      b = read4(p + n - 4) << 32 | read4(p + n - 4 - half);
    } else if (n) {
      a = (uint64_t)(uint8_t)p[0] << 16 | (uint64_t)(uint8_t)p[n >> 1] << 8 | (uint8_t)p[n - 1];
    }
  } else {
    uint64_t i = n;
    for (; i > 16; i -= 16, p += 16) h = mix(read8(p) ^ K0, read8(p + 8) ^ h);
    a = read8(p + i - 16);
    b = read8(p + i - 8);
  }
  return mix(K1 ^ n, mix(a ^ K0, b ^ h)) | 1;
}

ZHash *zs_hash_new(ZArena *a) {
  if (__builtin_expect(!seed(), 0)) set_seed();
  ZHash *h = zs_alloc(a, sizeof *h);
  *h = (ZHash){.arena = a, .mask = -1};
  return h;
}

#define TAG(mark) ((mark) >> 32 << 32)
#define FIND(NAME, ENTRY, SAME) \
  static ENTRY *NAME(const ZHash *h, uint64_t mark, int64_t size, KEY key) { \
    if (!h->cap) return NULL; \
    for (uint64_t i = mark >> 7;; i++) { \
      uint64_t at = h->index[i & (uint64_t)h->mask]; \
      if (!at) return NULL; \
      if ((at ^ mark) >> 32) continue; \
      ENTRY *e = (void *)(h->entries + ((at & 0xffffffff) - 1) * (uint64_t)size); \
      if (e->mark == mark && (SAME)) return e; \
    } \
  }
#define KEY int64_t
FIND(find_int, IntEntry, e->key == key)
#undef KEY
#define KEY const ZStr *
FIND(find_str, StrEntry, e->key.len == key->len && !memcmp(e->key.ptr, key->ptr, (size_t)key->len))
#undef KEY

void *zs_hash_find_int(const ZHash *h, int64_t key, int64_t size) { return find_int(h, hash_int(key), size, key); }
void *zs_hash_find_str(const ZHash *h, const ZStr *key, int64_t size) { return find_str(h, hash_str(key), size, key); }

static void index_pair(ZHash *h, uint64_t mark, int64_t n) {
  uint64_t i = mark >> 7;
  while (h->index[i & (uint64_t)h->mask]) i++;
  h->index[i & (uint64_t)h->mask] = TAG(mark) | (uint64_t)(n + 1);
}

// Makes room for one more pair: a table twice as large, or the same one
// without its deleted pairs when they are many.
__attribute__((noinline, cold)) static void hash_grow(ZHash *h, int64_t size) {
  char *from = h->entries;
  if (h->live > h->cap / 4 * 3 || !h->cap) {
    int64_t slots = h->cap ? (h->mask + 1) * 2 : 16;
    if (slots > (int64_t)1 << 32) zs_fail(0, 0, "this hash is too large");
    h->index = zs_alloc(h->arena, slots * 8);
    h->entries = zs_alloc(h->arena, slots / 8 * 5 * size);
    h->mask = slots - 1;
    h->cap = slots / 8 * 5;
  }
  memset(h->index, 0, (size_t)(h->mask + 1) * 8);
  int64_t n = 0;
  for (int64_t i = 0; i < h->len; i++) {
    char *e = from + i * size;
    uint64_t mark = ((IntEntry *)e)->mark;
    if (!mark) continue;
    if (h->entries + n * size != e) memcpy(h->entries + n * size, e, (size_t)size);
    index_pair(h, mark, n++);
  }
  h->len = n;
}
static void *hash_add(ZHash *h, uint64_t mark, int64_t size) {
  if (h->len == h->cap) hash_grow(h, size);
  index_pair(h, mark, h->len);
  IntEntry *e = (void *)(h->entries + h->len * size);
  e->mark = mark;
  h->len++, h->live++, h->added++;
  return e;
}
void *zs_hash_add_int(ZHash *h, int64_t key, int64_t size) {
  uint64_t mark = hash_int(key);
  IntEntry *e = find_int(h, mark, size, key);
  if (!e) e = hash_add(h, mark, size), e->key = key;
  return e;
}
// The key is copied to where the hash lives when it may not last as long.
void *zs_hash_add_str(ZHash *h, const ZStr *key, int64_t size, uint8_t copy) {
  uint64_t mark = hash_str(key);
  StrEntry *e = find_str(h, mark, size, key);
  if (e) return e;
  ZStr kept = *key;
  if (copy) kept.ptr = memcpy(zs_alloc(h->arena, key->len), key->ptr, (size_t)key->len);
  e = hash_add(h, mark, size);
  e->key = kept;
  return e;
}
void zs_hash_delete(ZHash *h, IntEntry *e) {
  if (!e) return;
  e->mark = 0;
  h->live--;
}
// The keys or the values, which are at `from` in each pair.
ZArray *zs_hash_list(ZArena *a, const ZHash *h, int64_t size, int64_t from, int64_t bytes) {
  ZArray *x = zs_array_new(a, h->live, bytes, 0, 0);
  char *to = x->data;
  for (int64_t i = 0; i < h->len; i++) {
    char *e = h->entries + i * size;
    if (((IntEntry *)e)->mark) memcpy(to, e + from, (size_t)bytes), to += bytes;
  }
  return x;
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
  if (count < 0) zs_fail(line, col, "`byteslice` needs a count of 0 or more");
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
// exponent: what Soli prints. A Float32 needs fewer, so it says so.
static int fmt_float(char *out, double v, int single) {
  if (isnan(v)) return sprintf(out, "NaN");
  if (isinf(v)) return sprintf(out, v < 0 ? "-inf" : "inf");
  if (v == trunc(v) && fabs(v) < (single ? 1e7 : 1e15)) return sprintf(out, "%.0f", v);
  char e[40];
  for (int p = 0; p < 17; p++) {
    snprintf(e, sizeof e, "%.*e", p, v);
    if (single ? strtof(e, NULL) == (float)v : strtod(e, NULL) == v) break;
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
  *out = copy(a, b, fmt_float(b, v, 0));
}
void zs_float32_str(ZStr *out, ZArena *a, float v) {
  char b[400];
  *out = copy(a, b, fmt_float(b, v, 1));
}

// ---- sums ------------------------------------------------------------------

// A sum of floats depends on the order of its additions. Here it is a fixed
// one, chosen for vector instructions: 128 bytes of partial sums, folded into a
// double every BLOCK elements, which also keeps a long sum of 32-bit numbers
// exact enough. Never contracted to a fused multiply-add: every machine gives
// the same digits.
#pragma STDC FP_CONTRACT OFF
#define BLOCK_SUM 1024
#define ALWAYS static inline __attribute__((always_inline))
#define SUMS(NAME, T, N) \
  typedef T NAME##_v __attribute__((vector_size(64), aligned(sizeof(T)), may_alias)); \
  ALWAYS double NAME(const T *a, const T *b, int64_t n) { \
    double sum = 0; \
    int64_t i = 0, whole = n / (2 * N) * (2 * N); \
    while (i < whole) { \
      int64_t stop = whole - i > BLOCK_SUM ? i + BLOCK_SUM : whole; \
      NAME##_v s = {0}, t = {0}; \
      for (; i < stop; i += 2 * N) { \
        const NAME##_v *x = (const void *)(a + i), *y = (const void *)(b + i); \
        s += b ? x[0] * y[0] : x[0]; \
        t += b ? x[1] * y[1] : x[1]; \
      } \
      for (int k = 0; k < N; k++) sum += (double)s[k] + (double)t[k]; \
    } \
    for (; i < n; i++) sum += b ? (double)a[i] * (double)b[i] : (double)a[i]; \
    return sum; \
  }
SUMS(sum_float, double, 8)
SUMS(sum_float32, float, 16)

#ifdef __x86_64__
// Every processor of the last ten years has AVX2, and a program that has to
// start on the others cannot use it everywhere.
#define WIDER(NAME, T) \
  __attribute__((target("avx2"))) static double NAME##_avx2(const T *a, const T *b, int64_t n) { return NAME(a, b, n); } \
  static double NAME##_any(const T *a, const T *b, int64_t n) { \
    return __builtin_cpu_supports("avx2") ? NAME##_avx2(a, b, n) : NAME(a, b, n); \
  }
#else
#define WIDER(NAME, T) static double NAME##_any(const T *a, const T *b, int64_t n) { return NAME(a, b, n); }
#endif
WIDER(sum_float, double)
WIDER(sum_float32, float)

static void same_length(const ZArray *a, const ZArray *b, int32_t line, int32_t col) {
  if (a->len == b->len) return;
  char m[120];
  snprintf(m, sizeof m, "`dot` needs two arrays of the same length, and these have %lld and %lld", (long long)a->len, (long long)b->len);
  zs_fail(line, col, m);
}
double zs_sum_float(const ZArray *a) { return sum_float_any((const double *)a->data, NULL, a->len); }
double zs_sum_float32(const ZArray *a) { return sum_float32_any((const float *)a->data, NULL, a->len); }
double zs_dot_float(const ZArray *a, const ZArray *b, int32_t line, int32_t col) {
  same_length(a, b, line, col);
  return sum_float_any((const double *)a->data, (const double *)b->data, a->len);
}
double zs_dot_float32(const ZArray *a, const ZArray *b, int32_t line, int32_t col) {
  same_length(a, b, line, col);
  return sum_float32_any((const float *)a->data, (const float *)b->data, a->len);
}
int64_t zs_sum_byte(const ZArray *a) {
  int64_t sum = 0;
  for (int64_t i = 0; i < a->len; i++) sum += (uint8_t)a->data[i];
  return sum;
}
static int64_t sum_int(const int64_t *a, const int64_t *b, int64_t n, uint8_t check, int32_t line, int32_t col) {
  uint64_t wrapped = 0;
  if (!check) {
    for (int64_t i = 0; i < n; i++) wrapped += (uint64_t)a[i] * (b ? (uint64_t)b[i] : 1);
    return (int64_t)wrapped;
  }
  int64_t sum = 0;
  for (int64_t i = 0; i < n; i++) {
    int64_t x = a[i];
    if (__builtin_expect((b && __builtin_mul_overflow(x, b[i], &x)) || __builtin_add_overflow(sum, x, &sum), 0)) zs_fail_overflow(line, col);
  }
  return sum;
}
int64_t zs_sum_int(const ZArray *a, uint8_t check, int32_t line, int32_t col) {
  return sum_int((const int64_t *)a->data, NULL, a->len, check, line, col);
}
int64_t zs_dot_int(const ZArray *a, const ZArray *b, uint8_t check, int32_t line, int32_t col) {
  same_length(a, b, line, col);
  return sum_int((const int64_t *)a->data, (const int64_t *)b->data, a->len, check, line, col);
}

// ---- output, time ----------------------------------------------------------

void zs_print_str(const ZStr *s) { fwrite(s->ptr, 1, (size_t)s->len, stdout); }
void zs_print_int(int64_t v) {
  char b[24], *p = fmt_int(b + 24, v);
  fwrite(p, 1, (size_t)(b + 24 - p), stdout);
}
void zs_print_float(double v) {
  char b[400];
  fwrite(b, 1, (size_t)fmt_float(b, v, 0), stdout);
}
void zs_print_float32(float v) {
  char b[400];
  fwrite(b, 1, (size_t)fmt_float(b, v, 1), stdout);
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
