// The part of the Zeus runtime for a system with a C library and threads.
#define _GNU_SOURCE // pthread_getattr_np
#include <errno.h>
#include <fcntl.h>
#include <glob.h>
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
#include <sys/stat.h>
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

// The turns go to the threads in parts, in order.
typedef struct {
  ZTurns *run;
  void **env;
  int64_t from;
  uint64_t turns, size;  // of the loop, and of a part
  _Atomic uint64_t next; // the first part that nobody took
  _Atomic uint64_t end;  // the first part that failed, or the number of parts
  pthread_mutex_t *lock;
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
      pthread_mutex_lock(l->lock);
      if (part < atomic_load(&l->end)) {
        atomic_store(&l->end, part);
        memcpy(l->error, z_error, sizeof l->error);
        l->failure = failure;
      }
      pthread_mutex_unlock(l->lock);
    }
  }
  z_inside = 0;
  z_failure = before;
  z_guard = outer;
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

static void breathe(void) {
#if defined __x86_64__
  __builtin_ia32_pause();
#elif defined __aarch64__
  __asm__ volatile("yield");
#endif
}

// The threads that help the first one. Between two loops they stay awake for a
// moment, as starting the next one is then a matter of nanoseconds, and sleep
// after that.
//
// `door` is the number of the loop, times 2^16, then OPEN while a helper can
// come in, then how many are in. The first thread closes it when no part is
// left, and waits only for those that are in.
enum { OPEN = 1 << 15, INSIDE = OPEN - 1, AWAKE = 50000 };
typedef struct {
  _Atomic uint64_t door;
  _Atomic int places, asleep, waiting, stop;
  int count;
  pthread_mutex_t lock;
  pthread_cond_t work, done;
  ZLoop loop;
  pthread_t threads[CORES];
} ZTeam;

// One team stays for the next calls, and `team_works` tells whether a loop has
// it. Another loop that a second thread of the host starts then has its own.
static ZTeam z_team = {.lock = PTHREAD_MUTEX_INITIALIZER, .work = PTHREAD_COND_INITIALIZER, .done = PTHREAD_COND_INITIALIZER};
static _Atomic int team_works;

// Waits for a loop after number `seen`. 0 is the end.
static uint64_t next_loop(ZTeam *t, uint64_t seen) {
  int64_t until = nanoseconds() + AWAKE;
  for (uint32_t i = 1;; i++) {
    uint64_t door = atomic_load(&t->door);
    if (atomic_load(&t->stop)) return 0;
    if (door >> 16 != seen) return door;
    breathe();
    if (i % 64 == 0 && nanoseconds() > until) break;
  }
  pthread_mutex_lock(&t->lock);
  atomic_fetch_add(&t->asleep, 1);
  while (atomic_load(&t->door) >> 16 == seen && !atomic_load(&t->stop)) pthread_cond_wait(&t->work, &t->lock);
  atomic_fetch_sub(&t->asleep, 1);
  pthread_mutex_unlock(&t->lock);
  return atomic_load(&t->stop) ? 0 : atomic_load(&t->door);
}
// A helper touches what is of its own thread only in a loop: the first time may
// wait for the lock that a system holds while it unloads this library.
static void *helper(void *team) {
  ZTeam *t = team;
  uint64_t seen = 0, door;
  int used = 0;
  while ((door = next_loop(t, seen))) {
    seen = door >> 16;
    while (door >> 16 == seen && door & OPEN && (int)(door & INSIDE) < atomic_load(&t->places)) {
      if (!atomic_compare_exchange_weak(&t->door, &door, door + 1)) continue;
      used = 1;
      take_parts(&t->loop);
      if ((atomic_fetch_sub(&t->door, 1) & (OPEN | INSIDE)) == 1 && atomic_load(&t->waiting)) {
        pthread_mutex_lock(&t->lock);
        pthread_cond_signal(&t->done);
        pthread_mutex_unlock(&t->lock);
      }
      break;
    }
  }
  if (used) {
    free(z_spare);
    z_spare = NULL;
  }
  return NULL;
}

static void gather(ZTeam *t) {
  memset(t, 0, sizeof *t);
  pthread_mutex_init(&t->lock, NULL);
  pthread_cond_init(&t->work, NULL);
  pthread_cond_init(&t->done, NULL);
}
// The C library of Linux reuses the stack of a thread that has ended. A fork
// while another thread prepares one leaves the child with memory that is freed
// twice, so a fork waits until no thread starts or ends here.
static pthread_mutex_t z_hiring = PTHREAD_MUTEX_INITIALIZER;
static void before_fork(void) { pthread_mutex_lock(&z_hiring); }
static void after_fork(void) { pthread_mutex_unlock(&z_hiring); }
// The child has none of the helpers.
static void in_child(void) {
  pthread_mutex_init(&z_hiring, NULL);
  gather(&z_team);
  atomic_store(&team_works, 0);
}
static void when_forked(void) { pthread_atfork(before_fork, after_fork, in_child); }

static void dismiss(ZTeam *t) {
  pthread_mutex_lock(&t->lock);
  atomic_store(&t->stop, 1);
  pthread_cond_broadcast(&t->work);
  pthread_mutex_unlock(&t->lock);
  pthread_mutex_lock(&z_hiring);
  while (t->count > 0) pthread_join(t->threads[--t->count], NULL);
  pthread_mutex_unlock(&z_hiring);
}
// Before this library is unloaded, or the process ends.
__attribute__((destructor)) static void unload(void) {
  if (!atomic_exchange(&team_works, 1)) dismiss(&z_team);
}
static void hire(ZTeam *t, int count) {
  if (t->count >= count) return;
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, when_forked);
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
  pthread_mutex_lock(&z_hiring);
  while (t->count < count && !pthread_create(&t->threads[t->count], &attr, helper, t)) t->count++;
  pthread_mutex_unlock(&z_hiring);
  pthread_sigmask(SIG_SETMASK, &mask, NULL);
  pthread_attr_destroy(&attr);
}

void zs_parallel(ZTurns *run, void **env, int64_t from, int64_t to, int32_t inclusive) {
  if (inclusive ? to < from : to <= from) return;
  uint64_t turns = (uint64_t)to - (uint64_t)from + (uint64_t)inclusive, first = 0;
  int threads = z_inside ? 1 : cores();
  if ((uint64_t)threads > turns) threads = (int)turns;
  // Starting the threads takes about as long as 0.1 ms of work, and a few
  // microseconds when they are awake. With many turns, the time of the first
  // ones tells whether it is worth it.
  if (threads > 1 && turns >= 1024) {
    int64_t start = nanoseconds();
    first = turns / 1024;
    run_turns(run, env, from, 0, first);
    int awake = atomic_load(&z_team.door) && !atomic_load(&z_team.asleep) && !atomic_load(&team_works);
    if ((nanoseconds() - start) * 1024 < (awake ? 20000 : 200000)) threads = 1;
  }
  if (threads == 1) return run_turns(run, env, from, first, turns - first);

  int own = atomic_exchange(&team_works, 1);
  ZTeam *t = own ? malloc(sizeof *t) : &z_team;
  if (!t) zs_fail(0, 0, "out of memory");
  if (own) gather(t);
  ZLoop *l = &t->loop;
  l->lock = &t->lock;
  l->run = run, l->env = env, l->from = (int64_t)((uint64_t)from + first), l->turns = turns - first;
  uint64_t parts = (uint64_t)threads * 32;
  l->size = l->turns / parts + (l->turns % parts != 0);
  uint64_t count = (l->turns - 1) / l->size + 1;
  atomic_store(&l->next, 0);
  atomic_store(&l->end, count);
  atomic_store(&t->places, threads - 1);
  atomic_store(&t->door, ((atomic_load(&t->door) >> 16) + 1) << 16 | OPEN);
  if (atomic_load(&t->asleep)) {
    pthread_mutex_lock(&t->lock);
    pthread_cond_broadcast(&t->work);
    pthread_mutex_unlock(&t->lock);
  }
  hire(t, threads - 1);
  take_parts(l);
  uint64_t door = atomic_fetch_and(&t->door, ~(uint64_t)OPEN);
  for (int i = 0; i < 2000 && door & INSIDE; i++) breathe(), door = atomic_load(&t->door);
  if (door & INSIDE) {
    pthread_mutex_lock(&t->lock);
    atomic_store(&t->waiting, 1);
    while (atomic_load(&t->door) & INSIDE) pthread_cond_wait(&t->done, &t->lock);
    atomic_store(&t->waiting, 0);
    pthread_mutex_unlock(&t->lock);
  }
  ZFailure failure = l->failure;
  int failed = atomic_load(&l->end) != count;
  char error[sizeof l->error];
  if (failed) memcpy(error, l->error, sizeof error);
  if (own) {
    dismiss(t);
    pthread_mutex_destroy(&t->lock), pthread_cond_destroy(&t->work), pthread_cond_destroy(&t->done);
    free(t);
  } else {
    atomic_store(&team_works, 0);
  }
  if (failed) {
    failure.message.ptr = error;
    fail(failure);
  }
}

// ---- files -----------------------------------------------------------------

_Noreturn __attribute__((cold)) static void fail_file(const char *what, const ZStr *path, int32_t line, int32_t col) {
  const char *why = strerror(errno);
  ZMessage m = {.len = 0};
  ZStr start = part(path, 0, char_place(path, 100));
  start.len = (int64_t)strnlen(start.ptr, (size_t)start.len);
  SAY(&m, "cannot "), say(&m, what, length(what)), SAY(&m, " '"), say(&m, start.ptr, (size_t)start.len);
  if (start.len < path->len) SAY(&m, "…");
  SAY(&m, "': "), say(&m, why, length(why));
  zs_fail(line, col, m.text);
}

// A path as C wants it. One that no file can have finds none.
typedef struct { char text[4096]; } ZPath;
static const char *c_path(ZPath *to, const ZStr *path) {
  size_t n = (size_t)path->len;
  if (n >= sizeof to->text || memchr(path->ptr, 0, n)) n = 0;
  memcpy(to->text, path->ptr, n);
  to->text[n] = 0;
  return to->text;
}
static int open_file(const char *path, int how, mode_t mode) {
  int fd;
  do fd = open(path, how | O_CLOEXEC, mode); while (fd < 0 && errno == EINTR);
  return fd;
}
// What the program reads with `input` is not read again.
enum { INPUT = -2 };
static ssize_t read_some(int fd, char *to, size_t size) {
  if (fd == INPUT) {
    size_t n = fread(to, 1, size, stdin);
    return n || !ferror(stdin) ? (ssize_t)n : -1;
  }
  ssize_t n;
  if (size > 1 << 30) size = 1 << 30;
  do n = read(fd, to, size); while (n < 0 && errno == EINTR);
  return n;
}
static int write_all(int fd, const char *from, size_t size) {
  while (size) {
    ssize_t n = write(fd, from, size > 1 << 30 ? 1 << 30 : size);
    if (n < 0 && errno == EINTR) continue;
    if (n < 0) return -1;
    from += n, size -= (size_t)n;
  }
  return 0;
}
// Closes a file without losing why something failed before.
static int close_after(int fd, int bad) {
  int why = errno, end = fd < 0 ? 0 : close(fd);
  if (bad) errno = why;
  return bad || end;
}

void zs_file_read(ZStr *out, ZArena *a, const ZStr *path, int32_t line, int32_t col) {
  ZPath name;
  struct stat about = {0};
  const char *p = c_path(&name, path);
  int fd = strcmp(p, "/dev/stdin") ? open_file(p, O_RDONLY, 0) : INPUT;
  if (fd != INPUT && (fd < 0 || fstat(fd, &about))) close_after(fd, 1), fail_file("read", path, line, col);
  // One more byte than there should be, to see the end without more room.
  int64_t len = 0, size = about.st_size > 0 ? about.st_size + 1 : BLOCK / 2;
  char *text = zs_alloc(a, size);
  for (ssize_t n; (n = read_some(fd, text + len, (size_t)(size - len)));) {
    if (n < 0) close_after(fd, 1), fail_file("read", path, line, col);
    if ((len += n) < size) continue;
    char *more = zs_alloc(a, size * 2);
    memcpy(more, text, (size_t)len);
    text = more, size *= 2;
  }
  close_after(fd, 0);
  *out = (ZStr){text, len};
}
static void write_file(const ZStr *path, const char *from, int64_t size, int how, int32_t line, int32_t col) {
  ZPath name;
  const char *p = c_path(&name, path);
  if (!strncmp(p, "/dev/", 5)) fflush(stdout); // it may be the same place
  int fd = open_file(p, O_WRONLY | O_CREAT | how, 0666);
  if (close_after(fd, fd < 0 || write_all(fd, from, (size_t)size))) fail_file("write", path, line, col);
}
void zs_file_write(const ZStr *path, const ZStr *s, int32_t line, int32_t col) { write_file(path, s->ptr, s->len, O_TRUNC, line, col); }
void zs_file_append(const ZStr *path, const ZStr *s, int32_t line, int32_t col) { write_file(path, s->ptr, s->len, O_APPEND, line, col); }
void zs_file_write_bytes(const ZStr *path, const ZArray *x, int32_t line, int32_t col) { write_file(path, x->data, x->len, O_TRUNC, line, col); }
void zs_file_append_bytes(const ZStr *path, const ZArray *x, int32_t line, int32_t col) { write_file(path, x->data, x->len, O_APPEND, line, col); }

static int about_file(const ZStr *path, struct stat *about) {
  ZPath name;
  return stat(c_path(&name, path), about);
}
_Bool zs_file_exists(const ZStr *path) {
  struct stat about;
  return !about_file(path, &about);
}
_Bool zs_file_is_file(const ZStr *path) {
  struct stat about;
  return !about_file(path, &about) && S_ISREG(about.st_mode);
}
_Bool zs_file_is_dir(const ZStr *path) {
  struct stat about;
  return !about_file(path, &about) && S_ISDIR(about.st_mode);
}
int64_t zs_file_size(const ZStr *path, int32_t line, int32_t col) {
  struct stat about;
  if (about_file(path, &about)) fail_file("read", path, line, col);
  return about.st_size;
}
void zs_file_delete(const ZStr *path, int32_t line, int32_t col) {
  ZPath name;
  if (unlink(c_path(&name, path))) fail_file("delete", path, line, col);
}
void zs_file_rename(const ZStr *path, const ZStr *to, int32_t line, int32_t col) {
  ZPath name, other;
  if (rename(c_path(&name, path), c_path(&other, to))) fail_file("rename", path, line, col);
}
void zs_file_copy(const ZStr *path, const ZStr *to, int32_t line, int32_t col) {
  ZPath name, other;
  struct stat about, there;
  int from = open_file(c_path(&name, path), O_RDONLY, 0);
  if (from < 0 || fstat(from, &about)) close_after(from, 1), fail_file("copy", path, line, col);
  // A file copied to itself would be cut first.
  if (!stat(c_path(&other, to), &there) && there.st_dev == about.st_dev && there.st_ino == about.st_ino) return (void)close(from);
  int fd = open_file(other.text, O_WRONLY | O_CREAT | O_TRUNC, about.st_mode & 0777);
  if (fd < 0) close_after(from, 1), fail_file("write", to, line, col);
  char some[1 << 15];
  ssize_t n;
  while ((n = read_some(from, some, sizeof some)) > 0)
    if (write_all(fd, some, (size_t)n)) close_after(from, 1), close_after(fd, 1), fail_file("write", to, line, col);
  if (close_after(from, n < 0)) close_after(fd, 1), fail_file("copy", path, line, col);
  if (close(fd)) fail_file("write", to, line, col);
}
void zs_mkdir_p(const ZStr *path, int32_t line, int32_t col) {
  ZPath name;
  struct stat about;
  char *p = name.text;
  c_path(&name, path);
  for (char *at = p; *p; at++) {
    if (*at != '/' && *at) continue;
    char end = *at;
    *at = 0;
    if (at > p && mkdir(p, 0777) && (errno != EEXIST || (!end && (stat(p, &about) || !S_ISDIR(about.st_mode)))))
      fail_file("make the folder", path, line, col);
    if (!end) return;
    *at = end;
  }
  errno = ENOENT;
  fail_file("make the folder", path, line, col);
}
ZArray *zs_file_glob(ZArena *a, const ZStr *pattern, int32_t line, int32_t col) {
  ZPath name;
  glob_t found = {0};
  int end = glob(c_path(&name, pattern), 0, NULL, &found);
  if (end == GLOB_NOSPACE) zs_fail(line, col, "out of memory");
  ZArray *x = zs_array_new(a, end ? 0 : (int64_t)found.gl_pathc, sizeof(ZStr), 0, 0);
  for (int64_t i = 0; i < x->len; i++) ((ZStr *)x->data)[i] = copy(a, found.gl_pathv[i], (int)strlen(found.gl_pathv[i]));
  globfree(&found);
  return x;
}

// ---- input, environment, arguments -----------------------------------------

// One line, without what ends it. The text has no address when there is no more.
void zs_input(ZStr *out, ZArena *a, const ZStr *question) {
  char *text = NULL;
  size_t room = 0;
  if (question) put(question->ptr, (size_t)question->len);
  fflush(stdout);
  ssize_t n = getline(&text, &room, stdin);
  *out = (ZStr){NULL, 0};
  if (n > 0) {
    if (text[n - 1] == '\n') n -= n > 1 && text[n - 2] == '\r' ? 2 : 1;
    char *p = zs_alloc(a, n + 1); // so that an empty line has an address too
    memcpy(p, text, (size_t)n);
    *out = (ZStr){p, n};
  }
  free(text);
}
static const char *variable(const ZStr *of) {
  ZPath name;
  return getenv(c_path(&name, of));
}
void zs_getenv(ZStr *out, ZArena *a, const ZStr *name) {
  const char *v = variable(name);
  *out = (ZStr){NULL, 0};
  if (!v) return;
  size_t n = strlen(v);
  char *p = zs_alloc(a, (int64_t)n + 1);
  memcpy(p, v, n);
  *out = (ZStr){p, (int64_t)n};
}
_Bool zs_hasenv(const ZStr *name) { return variable(name); }

static char **z_argv; // a library has none
static int z_argc;
ZArray *zs_argv(ZArena *a) {
  ZArray *x = zs_array_new(a, z_argc, sizeof(ZStr), 0, 0);
  for (int i = 0; i < z_argc; i++) ((ZStr *)x->data)[i] = (ZStr){z_argv[i], (int64_t)strlen(z_argv[i])};
  return x;
}
_Noreturn void zs_exit(int64_t code, int32_t line, int32_t col) {
#ifdef ZS_LIB
  (void)code;
  zs_fail(line, col, "a library cannot end the program that uses it");
#else
  (void)line, (void)col;
  exit((int)code);
#endif
}

// ---- time and start --------------------------------------------------------

double zs_clock(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

#ifndef ZS_LIB
void zs_main(ZArena *a);
int main(int count, char **arguments) {
  ZArena a;
  if (count) z_argc = count - 1, z_argv = arguments + 1;
  zs_arena_open(&a);
  zs_main(&a);
  zs_arena_close(&a);
  return fflush(stdout) ? 1 : 0;
}
#endif
