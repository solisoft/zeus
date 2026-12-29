// The part of the Zeus runtime for a system with a C library and threads.
#define _GNU_SOURCE // pthread_getattr_np
#include <errno.h>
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
#include "powers.h"

static uint64_t any_number(void) {
  uint64_t n;
  return getentropy(&n, sizeof n) ? (uint64_t)time(NULL) ^ (uint64_t)(uintptr_t)&n : n;
}
static void put(const char *text, size_t size) { fwrite(text, 1, size, stdout); }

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

#include "core.c"

// ---- failure ---------------------------------------------------------------

_Thread_local char z_error[512];
// In a parallel loop, a failure is not reported before all the turns end. It
// goes there, with its text in `z_error`.
static _Thread_local ZFailure *z_failure;

_Noreturn static void jump(ZGuard *g) { ZS_JUMP(g->jump); }

// How much of a text goes in `room` bytes, without a part of a character.
static int cut(ZStr s, int room) {
  if (s.len <= room) return (int)s.len;
  while (room && (s.ptr[room] & 0xC0) == 0x80) room--;
  return room;
}
_Noreturn static void leave(const ZFailure *f) {
  ZStr s = f->message;
  if (z_failure) {
    int size = cut(s, sizeof z_error);
    memcpy(z_error, s.ptr, (size_t)size);
    *z_failure = (ZFailure){{z_error, size}, f->line, f->col, f->thrown};
    close_to(z_guard->top);
    jump(z_guard);
  }
  const ZFile *file = file_of(f->line);
  int32_t line = f->line - file->before;
  if (z_guard) {
    char place[128];
    int size = snprintf(place, sizeof place, " at %s:%d:%d", file->name, line, f->col);
    if (size >= (int)sizeof place) size = sizeof place - 1;
    snprintf(z_error, sizeof z_error, "%.*s%s", cut(s, (int)sizeof z_error - 1 - size), s.ptr, place);
    close_to(z_guard->top);
    jump(z_guard);
  }
  fflush(stdout);
  fputs("error: ", stderr);
  fwrite(s.ptr, 1, (size_t)s.len, stderr);
  fprintf(stderr, "\n  --> %s:%d:%d\n", file->name, line, f->col);
  exit(1);
}

int32_t zs_try(ZBody *body, void *env, ZArena *arena, ZFailure *to, int32_t shown) {
  ZGuard guard = {.top = z_top, .caught = caught, .to = to, .arena = arena, .shown = shown, .outer = z_guard};
  int32_t end = FAILED;
  if (!ZS_SET(guard.jump)) {
    z_guard = &guard;
    end = body(env);
  }
  z_guard = guard.outer;
  return end;
}

// ---- parallel loops --------------------------------------------------------

// The turns go to the threads in parts, in order. The threads live as long as
// the loop: a library can be unloaded, and a process can fork.
typedef struct {
  ZTurns *run;
  void **env;
  int64_t from;
  uint64_t turns, size;  // of the loop, and of a part
  _Atomic uint64_t next; // the first part that nobody took
  _Atomic uint64_t end;  // the first part that failed, or the number of parts
  pthread_mutex_t lock;
  char error[512];
  ZFailure failure;
} ZLoop;

// A loop inside a parallel one runs on the core of its turn.
static _Thread_local int z_inside;

// Every part before one that failed runs to its end, so the error is always the
// first one, the same as without `parallel`.
static void take_parts(ZLoop *l) {
  ZGuard guard = {.top = z_top}, *outer = z_guard;
  ZFailure failure, *before = z_failure;
  z_guard = &guard;
  z_failure = &failure;
  z_inside = 1;
  for (;;) {
    uint64_t part = atomic_fetch_add(&l->next, 1);
    if (part >= atomic_load(&l->end)) break;
    if (!ZS_SET(guard.jump)) {
      uint64_t first = part * l->size, left = l->turns - first;
      run_turns(l->run, l->env, l->from, first, left < l->size ? left : l->size);
    } else {
      pthread_mutex_lock(&l->lock);
      if (part < atomic_load(&l->end)) {
        atomic_store(&l->end, part);
        memcpy(l->error, z_error, sizeof l->error);
        l->failure = failure;
      }
      pthread_mutex_unlock(&l->lock);
    }
  }
  z_inside = 0;
  z_failure = before;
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
    l.failure.message.ptr = l.error;
    fail(l.failure);
  }
}

// ---- time and start --------------------------------------------------------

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
