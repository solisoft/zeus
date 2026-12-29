// The part of the Zeus runtime for WebAssembly, where the page or the program
// around gives what a system does. One thread, and addresses of 32 bits.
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
FROM_JS("fail") _Noreturn void js_fail(const char *message, const char *file, int32_t line, int32_t col);
FROM_JS("print") void js_print(const char *text, size_t size);
FROM_JS("clock") double js_clock(void);
FROM_JS("random") uint32_t js_random(void);

typedef struct { const char *name; int32_t before; } ZFile;
extern const ZFile zs_files[] __attribute__((visibility("hidden")));

_Thread_local ZArena *z_top; // there is one thread, so a plain variable

// The exception goes through the functions that are running, and the one that
// was called from outside is then closed: see `zs_close`.
_Noreturn __attribute__((cold)) void zs_fail(int32_t line, int32_t col, const char *msg) {
  const ZFile *file = zs_files;
  while (file[1].name && line > file[1].before) file++;
  js_fail(msg, file->name, line - file->before, col);
}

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

static void free(void *p) {
  ZPiece *x = (ZPiece *)p - 1, **at = &pieces;
  while (*at && *at < x) at = &(*at)->next;
  x->next = *at;
  *at = x;
  if ((char *)x + x->size == (char *)x->next) x->size += x->next->size, x->next = x->next->next;
  ZPiece *before = at == &pieces ? NULL : (ZPiece *)at; // `next` comes first in a piece
  if (before && (char *)before + before->size == (char *)x) before->size += x->size, before->next = x->next;
}
void *zs_memory(size_t size) {
  size = ((size + 15) & ~(size_t)15) + sizeof(ZPiece);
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
    enum { PAGE = 1 << 16, LEAST = 16 };
    size_t pages = (size - 1) / PAGE + 1;
    if (pages < LEAST) pages = LEAST;
    size_t from = __builtin_wasm_memory_grow(0, pages);
    if (from == (size_t)-1) zs_fail(0, 0, "out of memory");
    ZPiece *more = (ZPiece *)(from * PAGE);
    more->size = pages * PAGE;
    free(more + 1);
  }
}

// The engine has a stack of its own, and stops when it is full. The one in this
// memory is at its start: past its end, the engine stops too.
static char *stack_limit(void) { return NULL; }

#include "core.c"

void zs_parallel(ZTurns *run, void **env, int64_t from, int64_t to, int32_t inclusive) {
  if (inclusive ? to < from : to <= from) return;
  run_turns(run, env, from, 0, (uint64_t)to - (uint64_t)from + (uint64_t)inclusive);
}
double zs_clock(void) { return js_clock(); }

// ---- calls from JS ---------------------------------------------------------

// A call from outside, which can happen during another one.
typedef struct { int64_t result[2]; ZArena arena; } ZCall;

ZCall *zs_open(void) {
  ZCall *c = zs_memory(sizeof *c);
  zs_arena_open(&c->arena);
  return c;
}
// What the call made ends here. After an exception, so do its other arenas.
void zs_close(ZCall *c) {
  while (z_top != &c->arena) zs_arena_close(z_top);
  zs_arena_close(&c->arena);
  free(c);
  flush();
}
ZArray *zs_given(ZCall *c, int32_t n, int32_t size) { return zs_array_new(&c->arena, n, size, 0, 0); }
