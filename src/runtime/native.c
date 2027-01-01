// The part of the Zeus runtime for a system with a C library and threads.
#define _GNU_SOURCE // pthread_getattr_np
#define _CRT_RAND_S // rand_s
#include <stdatomic.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include "runtime.h"
#include "powers.h"

// A stack, or any memory: from `low` until before `high`.
typedef struct { char *low, *high; } ZRange;

#ifdef _WIN32
#include "windows.c"
#else
#include "posix.c"
#endif

// Try a dot product without a branch on every multiply and add. The OR
// checks all operands at once. With at most 2^21 terms below 2^42 each,
// every partial sum fits in a signed Int. Unsigned arithmetic is defined
// even when the guess fails. In that case the caller repeats the original
// loop, so an overflow still reports the right operation and partial sum.
int64_t zs_small_dot(const uint64_t *a, const uint64_t *b, uint64_t n, int64_t initial) {
  const uint64_t limit = 1u << 21;
  if (initial || n < 32 || n > limit || (a[0] | b[0]) >= limit) return -1;
  uint64_t bits = 0, sum = 0;
  for (uint64_t i = 0; i < n; i++) {
    bits |= a[i] | b[i];
    sum += (uint64_t)(uint32_t)a[i] * (uint32_t)b[i];
  }
  return bits < limit ? (int64_t)sum : -1;
}

static void breathe(void) {
#if defined __x86_64__
  __builtin_ia32_pause();
#elif defined __aarch64__
  __asm__ volatile("yield");
#endif
}
static void see_memory(void) {}
enum { TICK = 0 }; // the clock is exact

static void put(const char *text, size_t size) { fwrite(text, 1, size, stdout); }

static int holds(ZRange r, const char *p) { return p >= r.low && p < r.high; }

// The lowest address a recursive function may use. Below it there is room for
// the runtime, and for the functions that do not recurse.
static char *lowest(ZRange r) {
  size_t room = (size_t)(r.high - r.low) / 4;
  return r.low + (room < 128 * 1024 ? room : 128 * 1024);
}

static ZRange own_stack(void) {
  static _Thread_local ZRange own;
  static _Thread_local int known;
  if (!known) {
    known = 1;
    own = find_stack();
  }
  return own;
}

// Each arena carries the limit, so a function reads it where its arena is. A
// caller can run on another stack than that of its thread, a coroutine for
// example. To find where it ends takes a tenth of a millisecond, so this gives
// 32 KB to start with, and `zs_deep` looks further.
static char *stack_limit(void) {
  char *here = __builtin_frame_address(0);
  ZRange own = own_stack();
  return holds(own, here) ? lowest(own) : here - 32 * 1024;
}

// New memory, or an error.
void *zs_memory(size_t size) {
  char *p = malloc(size);
  if (!p) zs_fail(0, "out of memory");
  wish_large_pages(p, size);
  return p;
}

// How many arrays of this thread the graphics card holds: see `card.c`.
static _Thread_local int32_t z_held;
static void let_go(const void *from, size_t size);
#define LET_GO(from, size) (z_held ? let_go(from, size) : (void)0)
#include "core.c"
// This thread is in a call that uses what the library keeps.
static _Thread_local int z_keeping;
#include "keep.c"

// A recursive function has come to the limit of its arena. It goes on if that
// was only the first one, or the one of another stack.
__attribute__((cold, preserve_most)) void zs_deep(ZAt at) {
  char *here = __builtin_frame_address(0);
  ZRange stack = own_stack();
  if (!holds(stack, here)) stack = find_memory(here);
  char *limit = holds(stack, here) ? lowest(stack) : NULL; // NULL checks nothing
  if (here < limit) zs_fail(at, "too many nested calls: this function calls itself too deeply, or without end");
  char *first = z_top->limit;
  for (ZArena *a = z_top; a && a->limit == first; a = a->outer) a->limit = limit;
}

// ---- failure ---------------------------------------------------------------

_Thread_local char z_error[512];

_Noreturn static void jump(ZGuard *g) {
  z_guard = g->outer;
  ZS_JUMP(g->jump);
}

// Runs a body, and answers how it ended.
static int32_t attempt(ZGuard *guard, ZBody *body, void *env) {
  if (ZS_SET(guard->jump)) return FAILED;
  z_guard = guard;
  int32_t end = body(env);
  z_guard = guard->outer;
  return end;
}

#include "team.c"

// What to do before the program ends, if something needs it.
// `volatile`: clang would call the only function there is by its name, and every
// program would have its code.
static void (*volatile z_at_end)(void);
static void at_end(void) {
  if (z_at_end) z_at_end();
}

_Noreturn static void leave(const ZFailure *f) {
  ZStr s = f->message;
  if (z_failure) leave_turn(f);
  ZPlace p = place_of(f->at);
  if (z_guard) {
    char place[128];
    int size = snprintf(place, sizeof place, " at %s:%d:%d", p.file, p.line, p.col);
    if (size >= (int)sizeof place) size = sizeof place - 1;
    snprintf(z_error, sizeof z_error, "%.*s%s", cut(s, (int)sizeof z_error - 1 - size), s.ptr, place);
    close_to(z_guard->top);
    jump(z_guard);
  }
  fflush(stdout);
  fputs("error: ", stderr);
  fwrite(s.ptr, 1, (size_t)s.len, stderr);
  fprintf(stderr, "\n  --> %s:%d:%d\n", p.file, p.line, p.col);
  at_end();
  exit(1);
}

int32_t zs_try(ZBody *body, void *env, ZArena *arena, ZFailure *to, int32_t shown) {
  ZGuard guard = {.top = z_top, .caught = caught, .to = to, .arena = arena, .shown = shown, .outer = z_guard};
  return attempt(&guard, body, env);
}

// ---- the threads of a parallel loop ----------------------------------------

static int cores(void) {
  static _Atomic int known;
  int n = atomic_load(&known);
  if (n) return n;
  const char *asked = getenv("ZEUS_THREADS");
  n = asked ? atoi(asked) : 0;
  if (n < 1) n = count_cores();
  n = n < 1 ? 1 : n > CORES ? CORES : n;
  atomic_store(&known, n);
  return n;
}

static void gather(ZTeam *t) {
  memset(t, 0, sizeof *t);
  new_lock(&t->lock), new_bell(&t->work), new_bell(&t->done);
}

// Does a loop have `z_team`? Another one that a second thread of the host starts
// then has its own.
static _Atomic int team_works;

// The calls that use what the library keeps are made one after the other.
static ZLock z_one_call = LOCK_READY;

// The C library of Linux reuses the stack of a thread that has ended. A fork
// while another thread prepares one leaves the child with memory that is freed
// twice, so a fork waits until no thread starts or ends here.
static ZLock z_hiring = LOCK_READY;
#ifndef _WIN32
// No call is in the middle of what the library keeps then, and the child finds
// all of it in its memory.
static void bring_kept(void);
static void before_fork(void) {
  if (!z_keeping) lock(&z_one_call), bring_kept();
  lock(&z_hiring);
}
static void after_fork(void) {
  unlock(&z_hiring);
  if (!z_keeping) unlock(&z_one_call);
}
static void forget_card(void);
// The child has none of the helpers, and not the graphics card.
static void in_child(void) {
  new_lock(&z_hiring);
  gather(&z_team);
  atomic_store(&team_works, 0);
  new_lock(&z_one_call);
  if (z_keeping) lock(&z_one_call);
  forget_card();
}
static void when_forked(void) { pthread_atfork(before_fork, after_fork, in_child); }
#endif
static void watch_forks(void) {
#ifndef _WIN32
  static pthread_once_t once = PTHREAD_ONCE_INIT;
  pthread_once(&once, when_forked);
#endif
}

static void dismiss(ZTeam *t) {
  lock(&t->lock);
  atomic_store(&t->stop, 1);
  ring_all(&t->work);
  unlock(&t->lock);
  lock(&z_hiring);
  while (t->count > 0) end_thread(t->threads[--t->count]);
  unlock(&z_hiring);
}
#ifndef _WIN32
// Before this library is unloaded, or the process ends.
__attribute__((destructor)) static void unload(void) {
  if (!atomic_exchange(&team_works, 1)) dismiss(&z_team);
  at_end();
}
#endif
static void hire(ZTeam *t, int count) {
  if (t->count >= count) return;
  watch_forks();
  lock(&z_hiring);
  t->count += start_threads(t->threads + t->count, count - t->count, helper, t);
  unlock(&z_hiring);
}

static ZTeam *take_team(void) {
  if (KEEPS_THREADS && !atomic_exchange(&team_works, 1)) return &z_team;
  ZTeam *t = malloc(sizeof *t);
  if (!t) zs_fail(0, "out of memory");
  gather(t);
  return t;
}
static int far(void) { return 0; }
// Starting them takes about as long as 0.1 ms of work, and a few microseconds
// when they are awake.
static int worth(int64_t work) {
  int awake = atomic_load(&z_team.door) && !atomic_load(&z_team.asleep) && !atomic_load(&team_works);
  return work >= (awake ? 20000 : 200000);
}
static void leave_team(ZTeam *t) {
  if (t == &z_team) return atomic_store(&team_works, 0);
  dismiss(t);
  end_lock(&t->lock), end_bell(&t->work), end_bell(&t->done);
  free(t);
}

// ---- the graphics card -----------------------------------------------------

#include "card.c"
#include "vulkan.c"

// After a failure in a library: its host sees what the card has of its arrays.
static int32_t give_all(void *unused) {
  (void)unused;
  zs_card_leave();
  return 0;
}
void zs_card_end(void) {
  ZGuard guard = {.top = z_top, .outer = z_guard};
  if (attempt(&guard, give_all, NULL) != FAILED) return;
  let_go((void *)1, UINTPTR_MAX - 1);
  free_card();
}

// ---- what a library keeps --------------------------------------------------

#ifndef _WIN32
static int32_t bring_all(void *unused) {
  (void)unused;
  zs_card_look();
  return 0;
}
static void bring_kept(void) {
  if (z_mine) return; // it comes from a call, whose arrays stay where they are
  find_kept();
  ZGuard guard = {.top = z_top, .outer = z_guard};
  attempt(&guard, bring_all, NULL); // the next call makes again what is lost
  free_card();
}
#endif

int32_t zs_keep_enter(void) {
  if (z_keeping) {
    snprintf(z_error, sizeof z_error, "this call comes from another one that uses what the library keeps");
    return 0;
  }
  watch_forks();
  lock(&z_one_call);
  z_keeping = 1;
  find_kept();
  if (atomic_exchange(&z_spoiled, 0)) forget_kept();
  return 1;
}
void zs_keep_leave(void) {
  z_keeping = 0;
  unlock(&z_one_call);
}

// ---- files -----------------------------------------------------------------

_Noreturn __attribute__((cold)) static void fail_file(const char *what, const ZStr *path, ZAt at) {
  const char *why = strerror(errno);
  ZMessage m = {.len = 0};
  ZStr start = part(path, 0, char_place(path, 100));
  start.len = (int64_t)strnlen(start.ptr, (size_t)start.len);
  SAY(&m, "cannot "), say(&m, what, length(what)), SAY(&m, " '"), say(&m, start.ptr, (size_t)start.len);
  if (start.len < path->len) SAY(&m, "…");
  SAY(&m, "': "), say(&m, why, length(why));
  zs_fail(at, m.text);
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
// What the program reads with `input` is not read again.
enum { ASKED = -2, PART = 1 << 30 };
static int64_t read_some(int fd, char *to, size_t size) {
  if (fd != ASKED) return read_part(fd, to, size > PART ? PART : size);
  size_t n = fread(to, 1, size, stdin);
  return n || !ferror(stdin) ? (int64_t)n : -1;
}
static int write_all(int fd, const char *from, size_t size) {
  while (size) {
    int64_t n = write_part(fd, from, size > PART ? PART : size);
    if (n < 0) return -1;
    from += n, size -= (size_t)n;
  }
  return 0;
}
// Closes a file without losing why something failed before.
static int close_after(int fd, int bad) {
  int why = errno, end = fd < 0 ? 0 : close_file(fd);
  if (bad) errno = why;
  return bad || end;
}

// `most` bytes of a file, or fewer when it ends before.
static void read_file(ZStr *out, ZArena *a, const ZStr *path, int64_t from, int64_t most, ZAt at) {
  ZPath name;
  ZAbout about = {0};
  const char *p = c_path(&name, path);
  int fd = strcmp(p, "/dev/stdin") ? open_file(p, O_RDONLY, 0) : ASKED;
  int bad = fd != ASKED && (fd < 0 || about_open(fd, &about));
  if (!bad && from && fd == ASKED) bad = 1, errno = ESPIPE;
  if (bad || (from && seek_file(fd, from))) close_after(fd == ASKED ? -1 : fd, 1), fail_file("read", path, at);
  // One more byte than there should be, to see the end without more room.
  int64_t len = 0, size = about.st_size > from ? about.st_size - from + 1 : BLOCK / 2;
  if (size > most) size = most;
  char *text = zs_alloc(a, size);
  for (int64_t n; len < most && (n = read_some(fd, text + len, (size_t)(size - len)));) {
    if (n < 0) close_after(fd, 1), fail_file("read", path, at);
    if ((len += n) < size || size == most) continue;
    int64_t next = size < most / 2 ? size * 2 : most;
    char *more = zs_alloc(a, next);
    memcpy(more, text, (size_t)len);
    text = more, size = next;
  }
  close_after(fd, 0);
  *out = (ZStr){text, len};
}
void zs_file_read(ZStr *out, ZArena *a, const ZStr *path, ZAt at) { read_file(out, a, path, 0, INT64_MAX, at); }
void zs_file_read_part(ZStr *out, ZArena *a, const ZStr *path, int64_t from, int64_t count, ZAt at) {
  if (from < 0) zs_fail(at, "a part of a file cannot start before the file");
  if (count < 0) zs_fail(at, "a part of a file cannot have a negative length");
  read_file(out, a, path, from, count, at);
}
static void write_file(const ZStr *path, const char *from, int64_t size, int how, ZAt at) {
  ZPath name;
  const char *p = c_path(&name, path);
  if (!strncmp(p, "/dev/", 5)) fflush(stdout); // it may be the same place
  int fd = open_file(p, O_WRONLY | O_CREAT | how, 0666);
  if (close_after(fd, fd < 0 || write_all(fd, from, (size_t)size))) fail_file("write", path, at);
}
void zs_file_write(const ZStr *path, const ZStr *s, ZAt at) { write_file(path, s->ptr, s->len, O_TRUNC, at); }
void zs_file_append(const ZStr *path, const ZStr *s, ZAt at) { write_file(path, s->ptr, s->len, O_APPEND, at); }
void zs_file_write_bytes(const ZStr *path, const ZArray *x, ZAt at) { write_file(path, x->data, x->len, O_TRUNC, at); }
void zs_file_append_bytes(const ZStr *path, const ZArray *x, ZAt at) { write_file(path, x->data, x->len, O_APPEND, at); }

static int about_file(const ZStr *path, ZAbout *about) {
  ZPath name;
  return about_path(c_path(&name, path), about);
}
_Bool zs_file_exists(const ZStr *path) {
  ZAbout about;
  return !about_file(path, &about);
}
_Bool zs_file_is_file(const ZStr *path) {
  ZAbout about;
  return !about_file(path, &about) && S_ISREG(about.st_mode);
}
_Bool zs_file_is_dir(const ZStr *path) {
  ZAbout about;
  return !about_file(path, &about) && S_ISDIR(about.st_mode);
}
int64_t zs_file_size(const ZStr *path, ZAt at) {
  ZAbout about;
  if (about_file(path, &about)) fail_file("read", path, at);
  return about.st_size;
}
void zs_file_delete(const ZStr *path, ZAt at) {
  ZPath name;
  if (delete_file(c_path(&name, path))) fail_file("delete", path, at);
}
void zs_file_rename(const ZStr *path, const ZStr *to, ZAt at) {
  ZPath name, other;
  if (move_file(c_path(&name, path), c_path(&other, to))) fail_file("rename", path, at);
}
void zs_file_copy(const ZStr *path, const ZStr *to, ZAt at) {
  ZPath name, other;
  ZAbout about, there;
  int from = open_file(c_path(&name, path), O_RDONLY, 0);
  if (from < 0 || about_open(from, &about)) close_after(from, 1), fail_file("copy", path, at);
  // A file copied to itself would be cut first.
  if (!about_path(c_path(&other, to), &there) && same_file(&about, &there)) return (void)close_file(from);
  int fd = open_file(other.text, O_WRONLY | O_CREAT | O_TRUNC, about.st_mode & 0777);
  if (fd < 0) close_after(from, 1), fail_file("write", to, at);
  char some[1 << 15];
  int64_t n;
  while ((n = read_some(from, some, sizeof some)) > 0)
    if (write_all(fd, some, (size_t)n)) close_after(from, 1), close_after(fd, 1), fail_file("write", to, at);
  if (close_after(from, n < 0)) close_after(fd, 1), fail_file("copy", path, at);
  if (close_file(fd)) fail_file("write", to, at);
}
void zs_mkdir_p(const ZStr *path, ZAt at) {
  ZPath name;
  ZAbout about;
  char *p = name.text;
  c_path(&name, path);
  for (char *to = p; *p; to++) {
    if (*to != '/' && *to) continue;
    char end = *to;
    *to = 0;
    if (to > p && make_folder(p)) {
      int why = errno;
      if (about_path(p, &about) || !S_ISDIR(about.st_mode)) {
        errno = why == EEXIST && end ? ENOTDIR : why;
        fail_file("make the folder", path, at);
      }
    }
    if (!end) return;
    *to = end;
  }
  errno = ENOENT;
  fail_file("make the folder", path, at);
}

// ---- names that agree with a pattern ----------------------------------------

// The character at `s`, which goes after it. A byte that is part of none stands
// for itself.
static uint32_t letter(const char **s, const char *end) {
  ZStr rest = {*s, end - *s};
  int size;
  uint32_t c = decode(&rest, 0, &size);
  if (c == NONE) c += (uint8_t)**s, size = 1;
  *s += size;
  return FOLDS_NAMES && c >= 'A' && c <= 'Z' ? c + 32 : c;
}
// The same in a pattern, where `\\*` is a star.
static uint32_t meant(const char **p, const char *end) {
  if (**p == '\\' && end - *p > 1) ++*p;
  return letter(p, end);
}
// Is `c` one of `[a-z]`, or none of `[!a-z]`? `p` goes from after the `[` to
// after the `]`. Without a `]` it is -1.
static int in_set(const char **p, const char *end, uint32_t c) {
  const char *q = *p;
  int others = q < end && (*q == '!' || *q == '^'), in = 0;
  q += others;
  for (const char *first = q; q < end && (q == first || *q != ']');) {
    uint32_t low = meant(&q, end), high = low;
    if (end - q > 1 && q[0] == '-' && q[1] != ']') q++, high = meant(&q, end);
    in |= low <= c && c <= high;
  }
  if (q >= end) return -1;
  *p = q + 1;
  return in != others;
}
static int agrees(const char *p, const char *p_end, const char *s, const char *s_end) {
  // After the last `*`, and what it leaves to the rest of the pattern.
  const char *star = NULL, *left = NULL;
  for (;;) {
    if (p < p_end && *p == '*') {
      star = ++p, left = s;
      continue;
    }
    if (p == p_end && s == s_end) return 1;
    if (p < p_end && s < s_end) {
      const char *q = p + 1, *next = s;
      uint32_t c = letter(&next, s_end);
      int same = *p == '?' ? 1 : *p == '[' ? in_set(&q, p_end, c) : -1;
      if (same < 0) q = p, same = meant(&q, p_end) == c;
      if (same) {
        p = q, s = next;
        continue;
      }
    }
    if (!star || left == s_end) return 0;
    letter(&left, s_end);
    p = star, s = left;
  }
}

static void found(ZArray *to, const char *path, size_t n) {
  if (to->len == to->cap) zs_array_grow(to, sizeof(ZStr));
  ((ZStr *)to->data)[to->len++] = copy(to->arena, path, (int)n);
}
// Adds the paths that start with the `n` bytes of `path`, and go on as the
// pattern says.
static void look(ZArray *to, ZPath *path, size_t n, const char *pattern) {
  size_t name = strcspn(pattern, "/"), part = name + strspn(pattern + name, "/");
  char *here = path->text + n;
  ZAbout about;
  if (n + part >= sizeof path->text) return;
  if (strcspn(pattern, "*?[\\") >= name) {
    memcpy(here, pattern, part);
    here[part] = 0;
    if (pattern[part]) return look(to, path, n + part, pattern + part);
    if (!about_path(path->text, &about)) found(to, path->text, n + part);
    return;
  }
  ZFolder all;
  const char *one;
  int folder;
  here[0] = 0;
  if (!open_folder(&all, path->text)) return;
  while ((one = next_name(&all, &folder))) {
    size_t size = strlen(one);
    // A name that hides is only found by a pattern that starts like it.
    if (one[0] == '.' && (pattern[0] != '.' || !one[1] || (one[1] == '.' && !one[2]))) continue;
    if (n + size + part - name >= sizeof path->text || !agrees(pattern, pattern + name, one, one + size)) continue;
    if (part > name && !folder) continue;
    memcpy(here, one, size);
    memcpy(here + size, pattern + name, part - name);
    here[size + part - name] = 0;
    if (pattern[part]) look(to, path, n + size + part - name, pattern + part);
    else if (part == name || folder > 0 || (!about_path(path->text, &about) && S_ISDIR(about.st_mode)))
      found(to, path->text, n + size + part - name);
  }
  close_folder(&all);
}
static int by_name(const void *a, const void *b) { return zs_str_cmp(a, b); }
ZArray *zs_file_glob(ZArena *a, const ZStr *pattern) {
  ZPath name, path;
  c_path(&name, pattern);
  for (char *p = name.text; TWO_SLASHES && *p; p++)
    if (*p == '\\') *p = '/';
  ZArray *x = zs_array_new(a, 0, sizeof(ZStr), 0);
  look(x, &path, 0, name.text);
  if (x->len) qsort(x->data, (size_t)x->len, sizeof(ZStr), by_name);
  return x;
}

// ---- input, environment, arguments -----------------------------------------

// One line, without what ends it. The text has no address when there is no more.
void zs_input(ZStr *out, ZArena *a, const ZStr *question) {
  char *text;
  if (question) put(question->ptr, (size_t)question->len);
  fflush(stdout);
  int64_t n = read_line(&text);
  *out = (ZStr){NULL, 0};
  if (n > 0) {
    if (text[n - 1] == '\n') n -= n > 1 && text[n - 2] == '\r' ? 2 : 1;
    char *p = zs_alloc(a, n + 1); // so that an empty line has an address too
    memcpy(p, text, (size_t)n);
    *out = (ZStr){p, n};
  }
  free(text);
}
void zs_getenv(ZStr *out, ZArena *a, const ZStr *of) {
  ZPath name;
  char *v = variable(c_path(&name, of));
  *out = (ZStr){NULL, 0};
  if (!v) return;
  size_t n = strlen(v);
  char *p = zs_alloc(a, (int64_t)n + 1);
  memcpy(p, v, n);
  *out = (ZStr){p, (int64_t)n};
  free(v);
}
_Bool zs_hasenv(const ZStr *of) {
  ZPath name;
  char *v = variable(c_path(&name, of));
  free(v);
  return v != NULL;
}

// ---- other programs ---------------------------------------------------------

int64_t zs_status(const ZArray *command, ZAt at) {
  const ZStr *all = (const ZStr *)command->data;
  size_t count = (size_t)command->len, size = 0;
  if (!count) zs_fail(at, "a command starts with the name of a program");
  for (size_t i = 0; i < count; i++) {
    if (all[i].len && memchr(all[i].ptr, 0, (size_t)all[i].len)) zs_fail(at, "a word of a command cannot have the character 0");
    size += (size_t)all[i].len + 1;
  }
  // The words follow the list of their addresses.
  char **words = zs_memory((count + 1) * sizeof *words + size), *to = (char *)(words + count + 1);
  for (size_t i = 0; i < count; i++) {
    words[i] = to;
    if (all[i].len) memcpy(to, all[i].ptr, (size_t)all[i].len);
    to += all[i].len;
    *to++ = 0;
  }
  words[count] = NULL;
  fflush(stdout); // what was written before comes first
  int end = run_program(words, (int)count), why = errno;
  free(words);
  errno = why;
  if (end < 0) fail_file("run", &all[0], at);
  return end;
}
void zs_warn(const ZStr *s) {
  fflush(stdout);
  fwrite(s->ptr, 1, (size_t)s->len, stderr);
  fputc('\n', stderr);
}

static char **z_argv; // a library has none
static int z_argc;
ZArray *zs_argv(ZArena *a) {
  ZArray *x = zs_array_new(a, z_argc, sizeof(ZStr), 0);
  for (int i = 0; i < z_argc; i++) ((ZStr *)x->data)[i] = (ZStr){z_argv[i], (int64_t)strlen(z_argv[i])};
  return x;
}
_Noreturn void zs_exit(int64_t code, ZAt at) {
#ifdef ZS_LIB
  (void)code;
  zs_fail(at, "a library cannot end the program that uses it");
#else
  (void)at;
  at_end();
  exit((int)(code & 255)); // the others say no more either
#endif
}

// ---- start -----------------------------------------------------------------

#ifndef ZS_LIB
void zs_main(ZArena *a);
static int program(int count, char **arguments) {
  ZArena a;
  if (count) z_argc = count - 1, z_argv = arguments + 1;
  keep_memory();
  zs_arena_open(&a);
  zs_main(&a);
  zs_arena_close(&a);
  at_end();
  return fflush(stdout) ? 1 : 0;
}
#endif
