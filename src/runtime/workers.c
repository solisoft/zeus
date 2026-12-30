// The threads of WebAssembly: workers that JavaScript starts, and that have the
// same memory. The one that runs the program may be the one that shows a page,
// and that one cannot sleep.
#include <stdatomic.h>

FROM_JS("now") double js_now(void);
FROM_JS("sleeps") int32_t js_sleeps(void);
FROM_JS("cores") int32_t js_cores(void);
FROM_JS("hire") void js_hire(void);

static int64_t nanoseconds(void) { return (int64_t)(js_now() * 1e6); }
// A browser rounds its clock, to 20 microseconds or less.
enum { TICK = 20000 };
static void breathe(void) { __asm__ volatile(""); }

// What a lock protects is a matter of nanoseconds.
typedef _Atomic int ZLock;
#define LOCK_READY 0
static void lock(ZLock *l) {
  while (atomic_exchange(l, 1))
    while (atomic_load(l)) breathe();
}
static void unlock(ZLock *l) { atomic_store(l, 0); }
static ZLock z_shared; // for the free memory

// How large the memory is. When a thread makes it grow, an engine tells the
// others a little later, and refuses until then what they do in the new part.
// To make it grow by nothing tells this one at once.
static _Atomic size_t z_pages;
static void see_memory(void) {
  while (__builtin_wasm_memory_size(0) < atomic_load(&z_pages)) __builtin_wasm_memory_grow(0, 0);
}
static void tell_memory(size_t pages) { atomic_store(&z_pages, pages); }

// How many times it rang.
typedef _Atomic int ZBell;
#define BELL_READY 0
static void wait_bell(ZBell *b, ZLock *l) {
  int seen = atomic_load(b);
  unlock(l);
  if (js_sleeps()) __builtin_wasm_memory_atomic_wait32((int *)b, seen, -1);
  else while (atomic_load(b) == seen) breathe();
  lock(l);
}
static void ring_all(ZBell *b) {
  atomic_fetch_add(b, 1);
  __builtin_wasm_memory_atomic_notify((int *)b, (unsigned)-1);
}
static void ring(ZBell *b) { ring_all(b); }

typedef int ZThread; // JavaScript knows them

// The stack of the first thread is at the start of the memory: past its end, an
// engine stops. That of a worker is after other things, so a function that
// calls itself looks at `z_low`. Under it there is room for the others.
enum { STACK = 1 << 20, ROOM = 128 * 1024 };
static _Thread_local char *z_low;
static char *stack_limit(void) { return z_low; }

static _Thread_local char z_error[512];
