// The part of the Zeus runtime for WebAssembly, where the page or the program
// around gives what a system does. Addresses have 32 bits. Only a program with
// a parallel loop has threads: clang then makes atomic instructions.
#include "runtime.h"
#include "powers.h"

// Copying is one instruction there.
#define memcpy(to, from, size) __builtin_memcpy(to, from, size)
#define memset(to, value, size) __builtin_memset(to, value, size)
#define memcmp compare
static int compare(const void *a, const void *b, size_t size) {
  const uint8_t *x = a, *y = b;
  for (size_t i = 0; i < size; i++)
    if (x[i] != y[i]) return x[i] < y[i] ? -1 : 1;
  return 0;
}

#define FROM_JS(name) __attribute__((import_module("js"), import_name(name)))
FROM_JS("fail") _Noreturn void js_fail(const char *message, size_t size, const char *file, int32_t line, int32_t col);
FROM_JS("jump") _Noreturn void js_jump(void);
FROM_JS("attempt") int32_t js_attempt(int32_t (*body)(void *env), void *env);
FROM_JS("print") void js_print(const char *text, size_t size);
FROM_JS("clock") double js_clock(void);
FROM_JS("random") uint32_t js_random(void);

#ifdef __wasm_atomics__
#include "workers.c"
#else
typedef int ZLock;
static ZLock z_shared;
static void lock(ZLock *l) { (void)l; }
static void unlock(ZLock *l) { (void)l; }
static void see_memory(void) {}
static void tell_memory(size_t pages) { (void)pages; }
// The engine has a stack of its own, and stops when it is full. The one in this
// memory is at its start: past its end, the engine stops too.
static char *stack_limit(void) { return NULL; }
#endif

static uint64_t any_number(void) { return (uint64_t)js_random() << 32 | js_random(); }

// ---- printing --------------------------------------------------------------

static char kept[4096];
static size_t waiting;
static void flush(void) {
  size_t size = waiting;
  waiting = 0; // first: what prints can call this module
  if (size) js_print(kept, size);
}
static void put(const char *text, size_t size) {
  if (size > sizeof kept - waiting) flush();
  if (size > sizeof kept) return js_print(text, size);
  memcpy(kept + waiting, text, size);
  waiting += size;
}

// ---- memory ----------------------------------------------------------------

// The free pieces, by address, so that two neighbours become one. A piece in
// use keeps its size in front of it.
typedef struct ZPiece { _Alignas(16) struct ZPiece *next; size_t size; } ZPiece;
static ZPiece *pieces;

static void give_back(void *p) {
  ZPiece *x = (ZPiece *)p - 1, **at = &pieces;
  while (*at && *at < x) at = &(*at)->next;
  x->next = *at;
  *at = x;
  if ((char *)x + x->size == (char *)x->next) x->size += x->next->size, x->next = x->next->next;
  ZPiece *before = at == &pieces ? NULL : (ZPiece *)at; // `next` comes first in a piece
  if (before && (char *)before + before->size == (char *)x) before->size += x->size, before->next = x->next;
}
enum { PAGE = 1 << 16, LEAST = 16 };

static void free(void *p) {
  lock(&z_shared);
  see_memory();
  give_back(p);
  unlock(&z_shared);
}
static void *find_piece(size_t size) {
  for (;;) {
    for (ZPiece **at = &pieces, *p; (p = *at); at = &p->next) {
      if (p->size < size) continue;
      if (p->size - size > 64) {
        ZPiece *rest = (ZPiece *)((char *)p + size);
        *rest = (ZPiece){p->next, p->size - size};
        p->size = size;
        *at = rest;
      } else {
        *at = p->next;
      }
      return p + 1;
    }
    size_t pages = (size - 1) / PAGE + 1;
    if (pages < LEAST) pages = LEAST;
    size_t from = __builtin_wasm_memory_grow(0, pages);
    if (from == (size_t)-1) return NULL;
    tell_memory(from + pages);
    ZPiece *more = (ZPiece *)(from * PAGE);
    more->size = pages * PAGE;
    give_back(more + 1);
  }
}
void *zs_memory(size_t size) {
  lock(&z_shared);
  see_memory();
  void *p = find_piece(((size + 15) & ~(size_t)15) + sizeof(ZPiece));
  unlock(&z_shared);
  if (!p) zs_fail(0, "out of memory");
  return p;
}

#ifdef __wasm_atomics__
// How many arrays the graphics card holds: see `card.c`.
static int32_t z_held;
static void let_go(const void *from, size_t size);
#define LET_GO(from, size) (z_held ? let_go(from, size) : (void)0)
static void breathe(void);
#endif
#include "core.c"
// The arena of the call that uses what the module keeps.
static ZArena *z_keeping;
#include "keep.c"

// ---- failure ---------------------------------------------------------------

// The exception goes through the functions that are running, and the one that
// was called from outside is then closed: see `zs_close`.
_Noreturn static void jump(ZGuard *g) {
  (void)g; // it is the last one, and JavaScript comes back to it
  js_jump();
}

// Runs a body, and answers how it ended.
static const char deep[] = "too many nested calls: a function calls itself too deeply, or without end";
static int32_t attempt(ZGuard *guard, ZBody *body, void *env) {
  enum { FULL = -2 }; // the stack, which only the engine sees
  z_guard = guard;
  int32_t end = js_attempt(body, env);
  z_guard = guard->outer;
  if (end != FULL) return end;
  close_to(guard->top);
  if (guard->to) *guard->to = (ZFailure){{deep, sizeof deep - 1}, 0, 0};
  return FAILED;
}

#ifdef __wasm_atomics__
#include "team.c"
#include "card.c"

// A worker has the card, and the same memory: what is asked is in `z_card`.
FROM_JS("card") int32_t js_card(void);
enum { IDLE, ASKED, DONE, WRONG };
void *zs_asked(void) { return &z_card; }
static int32_t take_card(int32_t kernel) { return (void)kernel, js_card(); }
static void free_card(void) {}
static int32_t has_card(void) { return js_card(); }
static int32_t ask(int32_t kernel) {
  z_card.kernel = kernel;
  atomic_store(&z_card.state, ASKED);
  __builtin_wasm_memory_atomic_notify((int *)&z_card.state, 1);
  while (atomic_load(&z_card.state) == ASKED) breathe();
  return atomic_exchange(&z_card.state, IDLE) == DONE;
}

// The memory of a worker: its stack, then `own` bytes for the variables that
// each thread has.
char *zs_room(int32_t own) {
  char *room = zs_memory(STACK + (size_t)own);
  memset(room + STACK, 0, (size_t)own);
  return room;
}
// What it does: it comes in, and never comes back.
void zs_help(char *room) {
  z_low = room + ROOM;
  helper(&z_team);
}
static int cores(void) {
  int n = js_cores();
  return n > CORES ? CORES : n;
}
static ZTeam *take_team(void) { return &z_team; }
static void leave_team(ZTeam *t) { (void)t; }
// They all start together, and come when they can: a page has to end what it does
// before.
static void hire(ZTeam *t, int count) {
  (void)count;
  if (!t->count) t->count = 1, js_hire();
}
static int far(void) { return !z_team.count; }
// Once they are there, it is as in `native.c`.
static int worth(int64_t work) {
  static int64_t before; // on one core
  if (z_team.count) return work >= (atomic_load(&z_team.asleep) ? 200000 : 20000);
  return work >= 200000 && (before += work) >= 4000000;
}

// A recursive function has come to the end of the stack of its worker.
__attribute__((cold, preserve_most)) void zs_deep(ZAt at) {
  (void)at; // as when an engine stops it
  zs_fail(0, deep);
}
#else
void zs_parallel(ZTurns *run, void **env, int64_t from, int64_t to, int32_t inclusive) {
  if (inclusive ? to < from : to <= from) return;
  run_turns(run, env, from, 0, (uint64_t)to - (uint64_t)from + (uint64_t)inclusive);
}
#endif

_Noreturn static void leave(const ZFailure *f) {
#ifdef __wasm_atomics__
  if (z_failure) leave_turn(f);
#endif
  ZPlace p = place_of(f->at);
  js_fail(f->message.ptr, (size_t)f->message.len, p.file, p.line, p.col);
}

int32_t zs_try(ZBody *body, void *env, ZArena *arena, ZFailure *to, int32_t shown) {
  ZGuard guard = {.top = z_top, .caught = caught, .to = to, .arena = arena, .shown = shown, .outer = z_guard};
  return attempt(&guard, body, env);
}
double zs_clock(void) { return js_clock(); }

// ---- calls from JS ---------------------------------------------------------

// A call from outside, which can happen during another one.
typedef struct { int64_t result[2]; ZArena arena; ZGuard *guard; void *stack; } ZCall;

ZCall *zs_open(void *stack) {
  ZCall *c = zs_memory(sizeof *c);
  c->stack = stack;
  zs_arena_open(&c->arena);
  c->guard = z_guard; // a failure of this call goes to who made it
  z_guard = NULL;
  return c;
}
// Where the stack was before the call: an exception leaves it where it is.
void *zs_before(ZCall *c) { return c->stack; }
// What the call made ends here. After an exception, so do its other arenas.
void zs_close(ZCall *c) {
  close_to(&c->arena);
  if (z_keeping == &c->arena) z_keeping = NULL;
  z_guard = c->guard;
  zs_arena_close(&c->arena);
  free(c);
  flush();
}
void zs_keep_enter(void) {
  if (z_keeping) zs_fail(0, "this call comes from another one that uses what the module keeps");
  z_keeping = z_top;
  if (z_spoiled) z_spoiled = 0, forget_kept();
}
ZArray *zs_given(ZCall *c, int32_t n, int32_t size) { return zs_array_new(&c->arena, n, size, 0); }
