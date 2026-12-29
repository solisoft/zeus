// What the runtime shares with the C that Zeus writes around a library.
#ifndef __wasm__
#include <setjmp.h>
#endif
#include <stddef.h>
#include <stdint.h>

#pragma GCC visibility push(hidden)

typedef struct { const char *ptr; int64_t len; } ZStr;

typedef struct ZBlock { _Alignas(16) struct ZBlock *prev; size_t size; } ZBlock;

typedef struct ZArena {
  char *ptr, *end;
  ZBlock *blocks;
  struct ZArena *outer;
  char *limit; // where recursion stops, see `stack_limit`
} ZArena;

typedef struct { char *data; int64_t len, cap; ZArena *arena; } ZArray;

// It starts like an array. The pairs are in the order they were added; the
// index finds them, and only it moves when a pair is looked for.
typedef struct {
  char *entries;
  int64_t len, cap; // the deleted pairs count, until there is no room left
  ZArena *arena;
  uint64_t *index;  // half of a hash and the number of a pair from 1, or 0
  int64_t mask;     // the size of the index, minus 1
  int64_t live, added;
} ZHash;

extern _Thread_local ZArena *z_top;

#ifndef __wasm__
// A library call sets a guard, and a failure jumps back to it: everything the
// call allocated is in arenas, so closing them leaves nothing behind.
typedef struct { jmp_buf jump; ZArena *top; } ZGuard;

extern _Thread_local ZGuard *z_guard;
extern _Thread_local char z_error[512];
#endif

_Noreturn void zs_fail(int32_t line, int32_t col, const char *msg);
void *zs_memory(size_t size);
void zs_arena_open(ZArena *a);
void zs_arena_close(ZArena *a);

#pragma GCC visibility pop
