// What the runtime shares with the C that Zeus writes around a library.
#include <stddef.h>
#include <stdint.h>
#if defined _WIN32 && defined __x86_64__
// See `windows.c`.
typedef uint64_t ZJump[30];
__attribute__((returns_twice)) int zs_set(ZJump to);
_Noreturn void zs_jump(ZJump to);
#define ZS_SET(jump) zs_set(jump)
#define ZS_JUMP(jump) zs_jump(jump)
#elif !defined __wasm__
#include <setjmp.h>
typedef jmp_buf ZJump;
// They leave the signals alone, which `setjmp` does not on every system.
#define ZS_SET(jump) _setjmp(jump)
#define ZS_JUMP(jump) _longjmp(jump, 1)
#endif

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

// A place in the program: 32 bits for a function, 16 for a line in it and 16 for
// a column. It stays the same when what comes before the function changes, and
// so does the code of the function. 0 is no place.
typedef uint64_t ZAt;

// What went wrong. The program chose the text if it is `thrown`: it is then
// shown as it is, and otherwise with its place.
typedef struct { ZStr message; ZAt at; int32_t thrown; } ZFailure;

// A library call and a `try` set a guard, and a failure goes back to it:
// everything that was allocated since is in arenas, so closing them leaves
// nothing behind.
typedef struct ZGuard {
  ZArena *top;
  struct ZGuard *outer;
  // Only a `try` has the rest: the function that takes the failure, and where
  // its text goes, if it is wanted.
  void (*caught)(struct ZGuard *, ZFailure);
  ZFailure *to;
  ZArena *arena;
  int32_t shown;
#ifndef __wasm__
  ZJump jump;
#endif
} ZGuard;

extern _Thread_local ZGuard *z_guard;
#ifndef __wasm__
extern _Thread_local char z_error[512];
#endif

_Noreturn void zs_fail(ZAt at, const char *msg);
void *zs_memory(size_t size);
void *zs_alloc(ZArena *a, int64_t bytes);
void zs_arena_open(ZArena *a);
void zs_arena_close(ZArena *a);

#pragma GCC visibility pop
