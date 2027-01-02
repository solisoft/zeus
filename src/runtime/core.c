// The part of the Zeus runtime that is the same everywhere: arenas, arrays,
// hashes, strings and numbers. It is compiled inside `native.c` or `wasm.c`,
// which say how to fail, to get memory and to print. It is part of every
// program, so it stays small.

// ---- numbers ---------------------------------------------------------------

#ifdef __wasm__
// It has no product of 64 bits by 64 with all its bits.
static uint64_t wide(uint64_t a, uint64_t b, uint64_t *low) {
  uint64_t a0 = (uint32_t)a, a1 = a >> 32, b0 = (uint32_t)b, b1 = b >> 32;
  uint64_t mid = a1 * b0 + (a0 * b0 >> 32);
  __asm__("" : "+r"(mid)); // or clang sees what this is, and calls `zs_product`
  uint64_t other = a0 * b1 + (uint32_t)mid;
  *low = a * b;
  return a1 * b1 + (mid >> 32) + (other >> 32);
}
// What clang calls for a product of 128 bits: usually it is in a library.
void zs_product(uint64_t *out, uint64_t a, uint64_t a_high, uint64_t b, uint64_t b_high) {
  uint64_t high = wide(a, b, out);
  out[1] = high + a * b_high + a_high * b;
}
#else
static uint64_t wide(uint64_t a, uint64_t b, uint64_t *low) {
  unsigned __int128 r = (unsigned __int128)a * b;
  *low = (uint64_t)r;
  return (uint64_t)(r >> 64);
}
#endif

// Writes `v` so that it ends at `end`, and returns where it starts.
static char *fmt_int(char *end, int64_t v) {
  uint64_t u = v < 0 ? 0 - (uint64_t)v : (uint64_t)v;
  do *--end = (char)('0' + u % 10); while (u /= 10);
  if (v < 0) *--end = '-';
  return end;
}

// ---- failure ---------------------------------------------------------------

// Where each function starts, in the order of their numbers. The first one is
// for a failure without a place.
typedef struct { const char *file; uint32_t function; int32_t line; } ZStart;
extern const ZStart zs_starts[] __attribute__((visibility("hidden")));
extern const int64_t zs_start_count __attribute__((visibility("hidden")));

typedef struct { const char *file; int32_t line, col; } ZPlace;

static ZPlace place_of(ZAt at) {
  int64_t first = 0, after = zs_start_count;
  while (after - first > 1) {
    int64_t half = (first + after) / 2;
    if (zs_starts[half].function <= at >> 32) first = half; else after = half;
  }
  const ZStart *s = &zs_starts[first];
  return (ZPlace){s->file, s->line + (int32_t)(at >> 16 & 0xffff), (int32_t)(at & 0xffff)};
}

_Thread_local ZArena *z_top;
_Thread_local ZGuard *z_guard;

_Noreturn static void leave(const ZFailure *f); // when no `try` is around
_Noreturn static void jump(ZGuard *g);          // back to a `try`

static size_t length(const char *text) {
  size_t n = 0;
  while (text[n]) n++;
  return n;
}
// A message in pieces, cut at the end of its room.
typedef struct { char text[400]; size_t len; } ZMessage;
static void say(ZMessage *m, const char *s, size_t len) {
  size_t left = sizeof m->text - 1 - m->len;
  if (len > left) len = left;
  memcpy(m->text + m->len, s, len);
  m->len += len;
  m->text[m->len] = 0;
}
static void say_int(ZMessage *m, int64_t v) {
  char b[24], *p = fmt_int(b + 24, v);
  say(m, p, (size_t)(b + 24 - p));
}
#define SAY(m, text) say(m, text, sizeof text - 1)

// Closed before the jump and not after it: they are on the stack we leave.
static void close_to(ZArena *top) {
  while (z_top != top) zs_arena_close(z_top);
}

// A program without a `try` does not have this.
__attribute__((cold)) static void caught(ZGuard *g, ZFailure f) {
  ZFailure *to = g->to;
  if (to) {
    // Without memory for the text there is a new failure, which comes here and
    // finds this one.
    g->to = NULL;
    *to = (ZFailure){{"out of memory", 13}, f.at, 0};
    ZMessage place = {.len = 0};
    if (g->shown && !f.thrown && f.at) {
      ZPlace p = place_of(f.at);
      SAY(&place, " at "), say(&place, p.file, length(p.file));
      SAY(&place, ":"), say_int(&place, p.line), SAY(&place, ":"), say_int(&place, p.col);
    }
    char *text = zs_alloc(g->arena, f.message.len + (int64_t)place.len);
    memcpy(text, f.message.ptr, (size_t)f.message.len);
    memcpy(text + f.message.len, place.text, place.len);
    f.message = (ZStr){text, f.message.len + (int64_t)place.len};
    *to = f;
  }
  close_to(g->top);
  jump(g);
}
_Noreturn __attribute__((cold)) static void fail(ZFailure f) {
  if (z_guard && z_guard->caught) z_guard->caught(z_guard, f);
  leave(&f);
}
_Noreturn __attribute__((cold)) void zs_fail(ZAt at, const char *msg) {
  fail((ZFailure){{msg, (int64_t)length(msg)}, at, 0});
}
// For the functions of the compiler that are written in Zeus.
_Noreturn __attribute__((cold)) void zs_fail_text(const ZStr *s, ZAt at) {
  ZMessage m = {.len = 0};
  say(&m, s->ptr, (size_t)s->len);
  zs_fail(at, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_user(const ZStr *s, ZAt at) {
  fail((ZFailure){*s, at, 1});
}
// After a `finally`.
_Noreturn __attribute__((cold)) void zs_fail_again(const ZFailure *f) { fail(*f); }

// Runs the body of a `try`, and answers how it ended.
typedef int32_t ZBody(void *env);
enum { FAILED = -1 };

_Noreturn __attribute__((cold)) void zs_fail_index(int64_t i, int64_t len, ZAt at) {
  ZMessage m = {.len = 0};
  SAY(&m, "index "), say_int(&m, i), SAY(&m, " is out of bounds (length "), say_int(&m, len), SAY(&m, ")");
  zs_fail(at, m.text);
}
// `count` elements from `i` on, for a vector.
_Noreturn __attribute__((cold)) void zs_fail_lanes(int64_t i, int64_t count, int64_t len, ZAt at) {
  ZMessage m = {.len = 0};
  say_int(&m, count), SAY(&m, " elements from index "), say_int(&m, i);
  SAY(&m, " are out of bounds (length "), say_int(&m, len), SAY(&m, ")");
  zs_fail(at, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_overflow(ZAt at) {
  zs_fail(at, "integer overflow: the result does not fit in an Int");
}
// `a[i] += x` wrote its result before this was known. The element gets back what
// it had.
_Noreturn __attribute__((cold)) void zs_fail_added(int64_t *element, int64_t x, ZAt at) {
  *element = (int64_t)((uint64_t)*element - (uint64_t)x);
  zs_fail_overflow(at);
}
_Noreturn __attribute__((cold)) void zs_fail_fit(int64_t v, int32_t bits, ZAt at) {
  ZMessage m = {.len = 0};
  say_int(&m, v), SAY(&m, " does not fit in Int"), say_int(&m, bits);
  zs_fail(at, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_zero(ZAt at) { zs_fail(at, "division by zero"); }
_Noreturn __attribute__((cold)) void zs_fail_empty(ZAt at) { zs_fail(at, "`pop` on an empty array"); }
_Noreturn __attribute__((cold)) void zs_fail_assert(ZAt at) { zs_fail(at, "assertion failed"); }
_Noreturn __attribute__((cold)) void zs_fail_key_int(int64_t key, ZAt at) {
  ZMessage m = {.len = 0};
  SAY(&m, "the key "), say_int(&m, key), SAY(&m, " is not in the hash");
  zs_fail(at, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_key_str(const ZStr *key, ZAt at) {
  ZMessage m = {.len = 0};
  SAY(&m, "the key \""), say(&m, key->ptr, key->len > 60 ? 60 : (size_t)key->len);
  if (key->len > 60) SAY(&m, "…");
  SAY(&m, "\" is not in the hash");
  zs_fail(at, m.text);
}
_Noreturn __attribute__((cold)) static void fail_power(int64_t n, ZAt at) {
  ZMessage m = {.len = 0};
  SAY(&m, "an Int has no power "), say_int(&m, n), SAY(&m, ": start from a Float, as in `n.to_f.pow("), say_int(&m, n), SAY(&m, ")`");
  zs_fail(at, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_walk(ZAt at) {
  zs_fail(at, "a key was added to the hash during a loop over it");
}

// ---- arenas ----------------------------------------------------------------

#define BLOCK (64 * 1024)
#define BLOCK_MAX (8 * 1024 * 1024)

#ifndef __has_feature
#define __has_feature(name) 0
#endif
#if __has_feature(address_sanitizer)
// For `tests/random`: no byte is lawful but those that were asked for, each
// piece has a gap after it, and none is used twice.
#include <sanitizer/asan_interface.h>
enum { GAP = 16, KEEPS_BLOCKS = 0, ALONE = 64 };
#define HIDE(from, to) ASAN_POISON_MEMORY_REGION(from, (size_t)((to) - (from)))
#define SHOW(from, bytes) ASAN_UNPOISON_MEMORY_REGION(from, (size_t)(bytes))
#else
enum { GAP = 0, KEEPS_BLOCKS = 1, ALONE = 1024 * 1024 };
#define HIDE(from, to) ((void)0)
#define SHOW(from, bytes) ((void)0)
#endif

// In a browser, what the graphics card holds of a block goes with it.
#ifndef LET_GO
#define LET_GO(from, size) ((void)0)
#endif

// One block is kept per thread, so an arena in a loop does not call malloc.
static _Thread_local ZBlock *z_spare;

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
    LET_GO(b, b->size);
    if (KEEPS_BLOCKS && b->size == BLOCK && !z_spare) z_spare = b;
    else free(b);
    b = prev;
  }
  z_top = a->outer;
}

__attribute__((noinline, cold)) static void *alloc_slow(ZArena *a, size_t size) {
  size_t want = a->ptr ? a->blocks->size * 2 : BLOCK;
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
  HIDE((char *)(b + 1), a->end);
  return b + 1;
}

void *zs_alloc(ZArena *a, int64_t bytes) {
  if (sizeof(size_t) < 8 && bytes > INT32_MAX) zs_fail(0, "out of memory");
  size_t size = (((size_t)bytes + 15) & ~(size_t)15) + GAP;
  void *p = a->ptr;
  if ((size_t)(a->end - a->ptr) >= size && p) a->ptr += size;
  else p = alloc_slow(a, size);
  SHOW(p, bytes);
  return p;
}

// The items of an array or of a hash, which move when there are more. From `ALONE`
// bytes on, they have a block for themselves, which goes when they leave it: what
// grows does not keep all its old places until the arena ends.
#define BLOCK_FOR(bytes) ((((size_t)(bytes) + 15) & ~(size_t)15) + GAP + sizeof(ZBlock))

static void *new_items(ZArena *a, int64_t bytes) {
  if (bytes < ALONE || (sizeof(size_t) < 8 && bytes > INT32_MAX)) return zs_alloc(a, bytes);
  ZBlock *b = zs_memory(BLOCK_FOR(bytes));
  // The first block is the one being filled, once there is one.
  ZBlock **at = a->ptr ? &a->blocks->prev : &a->blocks;
  *b = (ZBlock){.prev = *at, .size = BLOCK_FOR(bytes)};
  *at = b;
  HIDE((char *)(b + 1), (char *)b + b->size);
  SHOW(b + 1, bytes);
  return b + 1;
}

static void leave_items(ZArena *a, void *items, int64_t bytes) {
  HIDE((char *)items, (char *)items + bytes);
  if (bytes < ALONE) return;
  // Those that a library was given are in none of them.
  for (ZBlock **at = a->ptr ? &a->blocks->prev : &a->blocks, *b; (b = *at); at = &b->prev) {
    if (b + 1 != items || b->size != BLOCK_FOR(bytes)) continue;
    *at = b->prev;
    LET_GO(b, b->size);
    free(b);
    return;
  }
}

ZArray *zs_array_new(ZArena *a, int64_t n, int64_t elem, ZAt at) {
  int64_t bytes;
  if (n < 0) zs_fail(at, "an array cannot have a negative length");
  if (__builtin_mul_overflow(n, elem, &bytes) || bytes > INT64_MAX / 2) zs_fail(at, "this array is too large");
  ZArray *x = zs_alloc(a, sizeof *x);
  x->data = new_items(a, bytes);
  x->len = x->cap = n;
  x->arena = a;
  return x;
}

// Makes room for `cap` items.
static void grow_to(ZArray *x, int64_t cap, int64_t elem) {
  ZArena *a = x->arena;
  int64_t old = (x->cap * elem + 15) & ~15ll, new = (cap * elem + 15) & ~15ll;
  if (x->data + old == a->ptr && a->end - x->data >= new && new < ALONE) {
    a->ptr = x->data + new; // The last thing allocated grows where it is.
  } else {
    char *p = new_items(a, cap * elem);
    memcpy(p, x->data, (size_t)(x->len * elem));
    leave_items(a, x->data, x->cap * elem);
    x->data = p;
  }
  x->cap = cap;
}

static int64_t next_cap(const ZArray *x) { return x->cap < 4 ? 8 : x->cap * 2; }

void zs_array_grow(ZArray *x, int64_t elem) { grow_to(x, next_cap(x), elem); }

// Makes room for `more` items after those that are there.
void zs_array_room(ZArray *x, int64_t more, int64_t elem) {
  int64_t next = next_cap(x), want = x->len + more;
  grow_to(x, next < want ? want : next, elem);
}

// ---- sorting ---------------------------------------------------------------

// Every key becomes a number that sorts like it, with the place it comes from.
typedef struct { uint64_t key; int64_t at; } ZKey;
// The type of the items of an array: `Ty::kind` gives it.
enum { KIND_INT, KIND_FLOAT, KIND_FLOAT32, KIND_BYTE, KIND_STR, KIND_BOOL, KIND_INT8, KIND_INT16, KIND_INT32, KIND_FLOAT16 };

// As the code of a program does it: see `HALF`.
static inline float half_to_float(uint16_t h) {
  uint32_t rest = h & 0x7fff, wide = rest << 13;
  uint32_t usual = wide + (112u << 23), endless = wide + (224u << 23), tiny = wide + (113u << 23);
  float f;
  memcpy(&f, &tiny, 4);
  f -= 0x1p-14f;
  memcpy(&tiny, &f, 4);
  uint32_t bits = (rest < 0x400 ? tiny : rest >= 0x7c00 ? endless : usual) | (uint32_t)(h & 0x8000) << 16;
  memcpy(&f, &bits, 4);
  return f;
}
// An item that is a whole number.
static inline int64_t whole_item(const char *data, int64_t i, int kind) {
  switch (kind) {
    case KIND_INT8: return ((const int8_t *)data)[i];
    case KIND_INT16: return ((const int16_t *)data)[i];
    case KIND_INT32: return ((const int32_t *)data)[i];
    case KIND_INT: return ((const int64_t *)data)[i];
    default: return ((const uint8_t *)data)[i];
  }
}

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
      case KIND_FLOAT: out[i].key = float_key(((const double *)data)[i]); break;
      case KIND_FLOAT32: out[i].key = float_key((double)((const float *)data)[i]); break;
      case KIND_FLOAT16: out[i].key = float_key((double)half_to_float(((const uint16_t *)data)[i])); break;
      case KIND_STR: out[i].key = 0; break; // see `sort_texts`
      default: out[i].key = (uint64_t)whole_item(data, i, kind) ^ 1ull << 63;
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
  ZArray *out = zs_array_new(a, n, size, 0);
  if (n == 0) return out;
  ZArena work;
  zs_arena_open(&work);
  ZKey *k = zs_alloc(&work, n * (int64_t)sizeof *k);
  read_keys(k, keys->data, n, kind);
  ZKey *other = zs_alloc(&work, n * (int64_t)sizeof *k);
  if (kind == KIND_STR) sort_texts(k, other, n, (const ZStr *)keys->data, 0);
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

typedef void ZTurns(void **env, ZArena *arena, int64_t first, int64_t last);

static void run_turns(ZTurns *run, void **env, int64_t from, uint64_t first, uint64_t count) {
  ZArena a;
  zs_arena_open(&a);
  first += (uint64_t)from;
  run(env, &a, (int64_t)first, (int64_t)(first + count - 1));
  zs_arena_close(&a);
}

// What a turn writes must not be in what another one reads.
_Bool zs_overlap(const ZArray *a, const ZArray *b, int64_t size) {
  uintptr_t x = (uintptr_t)a->data, y = (uintptr_t)b->data;
  return a == b || (a->len && b->len && x < y + (uintptr_t)(b->len * size) && y < x + (uintptr_t)(a->len * size));
}

// ---- hashes ----------------------------------------------------------------

// The start of each pair, whatever its value. A mark of 0 is a deleted pair;
// the others are hashes, made odd.
typedef struct { uint64_t mark; int64_t key; } IntEntry;
typedef struct { uint64_t mark; ZStr key; } StrEntry;

#define K0 0xa0761d6478bd642fu
#define K1 0xe7037ed1a0b428dbu

static uint64_t mix(uint64_t a, uint64_t b) {
  uint64_t low, high = wide(a, b, &low);
  return low ^ high;
}
static uint64_t read8(const char *p) { uint64_t v; memcpy(&v, p, 8); return v; }
static uint64_t read4(const char *p) { uint32_t v; memcpy(&v, p, 4); return v; }

// Different in each process, so nobody can prepare keys that all collide. The
// first hash sets it; a thread that comes second takes the same one.
static uint64_t kept_seed;
static uint64_t seed(void) { return __atomic_load_n(&kept_seed, __ATOMIC_RELAXED); }
__attribute__((noinline, cold)) static void set_seed(void) {
  uint64_t s = any_number(), none = 0;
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
  int64_t old = h->cap;
  if (h->live > h->cap / 4 * 3 || !h->cap) {
    int64_t slots = h->cap ? (h->mask + 1) * 2 : 16;
    if (slots > (int64_t)1 << 32) zs_fail(0, "this hash is too large");
    // Both first: without memory, the hash stays as it was.
    uint64_t *index = new_items(h->arena, slots * 8);
    h->entries = new_items(h->arena, slots / 8 * 5 * size);
    if (old) leave_items(h->arena, h->index, (h->mask + 1) * 8);
    h->index = index;
    h->mask = slots - 1;
    h->cap = slots / 8 * 5;
  }
  memset(h->index, 0, (size_t)(h->mask + 1) * 8);
  int64_t n = 0;
  if (h->live < h->len) {
    for (int64_t i = 0; i < h->len; i++) {
      char *e = from + i * size;
      if (!((IntEntry *)e)->mark) continue;
      if (h->entries + n * size != e) memcpy(h->entries + n * size, e, (size_t)size);
      n++;
    }
    h->len = n;
  } else if (h->len) {
    memcpy(h->entries, from, (size_t)(h->len * size));
  }
  if (h->cap > old && old) leave_items(h->arena, from, old * size);
  // Each pair goes to a place that is far from the one before, and a large table
  // is not in the cache. The memory brings the next places meanwhile.
  enum { AHEAD = 16 };
  for (int64_t i = 0; i < h->len; i++) {
    const IntEntry *e = (void *)(h->entries + i * size);
    if (i + AHEAD < h->len) {
      const IntEntry *next = (const void *)((const char *)e + AHEAD * size);
      __builtin_prefetch(&h->index[(next->mark >> 7) & (uint64_t)h->mask], 1);
    }
    index_pair(h, e->mark, i);
  }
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
void *zs_hash_add_str(ZHash *h, const ZStr *key, int64_t size, _Bool copy) {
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
  ZArray *x = zs_array_new(a, h->live, bytes, 0);
  char *to = x->data;
  for (int64_t i = 0; i < h->len; i++) {
    char *e = h->entries + i * size;
    if (((IntEntry *)e)->mark) memcpy(to, e + from, (size_t)bytes), to += bytes;
  }
  return x;
}

#include "text.c"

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
        const NAME##_v *x = (const void *)(a + i), *y = b ? (const void *)(b + i) : NULL; \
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
    return has_avx2() ? NAME##_avx2(a, b, n) : NAME(a, b, n); \
  }
#else
#define WIDER(NAME, T) static double NAME##_any(const T *a, const T *b, int64_t n) { return NAME(a, b, n); }
#endif
WIDER(sum_float, double)
WIDER(sum_float32, float)

static void same_length(const ZArray *a, const ZArray *b, ZAt at) {
  if (a->len == b->len) return;
  ZMessage m = {.len = 0};
  SAY(&m, "`dot` needs two arrays of the same length, and these have "), say_int(&m, a->len);
  SAY(&m, " and "), say_int(&m, b->len);
  zs_fail(at, m.text);
}
double zs_sum_float(const ZArray *a) { return sum_float_any((const double *)a->data, NULL, a->len); }
double zs_sum_float32(const ZArray *a) { return sum_float32_any((const float *)a->data, NULL, a->len); }
double zs_dot_float(const ZArray *a, const ZArray *b, ZAt at) {
  same_length(a, b, at);
  return sum_float_any((const double *)a->data, (const double *)b->data, a->len);
}
double zs_dot_float32(const ZArray *a, const ZArray *b, ZAt at) {
  same_length(a, b, at);
  return sum_float32_any((const float *)a->data, (const float *)b->data, a->len);
}
// The lowest or the highest of `n` numbers, one or more. It is the one that a loop
// with `if x < best` finds: a NaN is only the answer when it comes first, and of
// 0.0 and -0.0 the first one is.
#define EXTREME(NAME, T, LANES, IS) \
  ALWAYS T NAME(const T *a, int64_t n) { \
    T best = a[0]; \
    int64_t i = 0, whole = n / LANES * LANES; \
    if (whole > 0) { \
      T s[LANES]; \
      for (int k = 0; k < LANES; k++) s[k] = best; \
      for (; i < whole; i += LANES) \
        for (int k = 0; k < LANES; k++) s[k] = a[i + k] IS s[k] ? a[i + k] : s[k]; \
      for (int k = 0; k < LANES; k++) best = s[k] IS best ? s[k] : best; \
    } \
    for (; i < n; i++) best = a[i] IS best ? a[i] : best; \
    if ((T)0.5 != 0 && best == 0) { \
      i = 0; \
      while (a[i] != 0) i++; \
      best = a[i]; \
    } \
    return best; \
  }
#ifdef __x86_64__
#define EXTREME_ANY(NAME, T, LANES, IS) \
  EXTREME(NAME, T, LANES, IS) \
  __attribute__((target("avx2"))) static T NAME##_avx2(const T *a, int64_t n) { return NAME(a, n); } \
  T zs_##NAME(const ZArray *a) { \
    const T *items = (const T *)a->data; \
    return has_avx2() ? NAME##_avx2(items, a->len) : NAME(items, a->len); \
  }
#else
#define EXTREME_ANY(NAME, T, LANES, IS) \
  EXTREME(NAME, T, LANES, IS) \
  T zs_##NAME(const ZArray *a) { return NAME((const T *)a->data, a->len); }
#endif
EXTREME_ANY(min_float, double, 16, <)
EXTREME_ANY(max_float, double, 16, >)
EXTREME_ANY(min_float32, float, 32, <)
EXTREME_ANY(max_float32, float, 32, >)
EXTREME_ANY(min_int, int64_t, 16, <)
EXTREME_ANY(max_int, int64_t, 16, >)

// Small whole numbers. The products of a block are added in 32 bits.
#define SMALL_SUMS(NAME, T, WIDE) \
  static int64_t sum_##NAME(const T *a, int64_t n) { \
    int64_t sum = 0; \
    for (int64_t i = 0; i < n; i++) sum += a[i]; \
    return sum; \
  } \
  ALWAYS int64_t dots_##NAME(const T *a, const T *b, int64_t n) { \
    int64_t sum = 0; \
    for (int64_t i = 0; i < n;) { \
      int64_t stop = n - i > 32768 ? i + 32768 : n; \
      WIDE part = 0; \
      for (; i < stop; i++) part += (WIDE)(a[i] * b[i]); \
      sum += part; \
    } \
    return sum; \
  } \
  WIDER_WHOLE(NAME, T) \
  int64_t zs_sum_##NAME(const ZArray *a) { return sum_##NAME((const T *)a->data, a->len); } \
  int64_t zs_dot_##NAME(const ZArray *a, const ZArray *b, ZAt at) { \
    same_length(a, b, at); \
    return dot_##NAME((const T *)a->data, (const T *)b->data, a->len); \
  }
#ifdef __x86_64__
#define WIDER_WHOLE(NAME, T) \
  __attribute__((target("avx2"))) static int64_t dot_##NAME##_avx2(const T *a, const T *b, int64_t n) { \
    return dots_##NAME(a, b, n); \
  } \
  static int64_t dot_##NAME(const T *a, const T *b, int64_t n) { \
    return has_avx2() ? dot_##NAME##_avx2(a, b, n) : dots_##NAME(a, b, n); \
  }
#else
#define WIDER_WHOLE(NAME, T) \
  static int64_t dot_##NAME(const T *a, const T *b, int64_t n) { return dots_##NAME(a, b, n); }
#endif
SMALL_SUMS(byte, uint8_t, uint32_t)
SMALL_SUMS(int8, int8_t, int32_t)
SMALL_SUMS(int16, int16_t, int64_t)

int64_t zs_sum_int32(const ZArray *a) {
  int64_t sum = 0;
  for (int64_t i = 0; i < a->len; i++) sum += ((const int32_t *)a->data)[i];
  return sum;
}
// A product fits in 64 bits, and their sum may not: its halves are added apart.
ALWAYS void halves_of(const int32_t *a, const int32_t *b, int64_t n, int64_t *high, int64_t *low) {
  int64_t h = 0, l = 0;
  for (int64_t i = 0; i < n; i++) {
    int64_t p = (int64_t)a[i] * b[i];
    h += (int32_t)((uint64_t)p >> 32), l += (uint32_t)p;
  }
  *high = h + (l >> 32), *low = (uint32_t)l;
}
ALWAYS double add_halves(const uint16_t *a, const uint16_t *b, int64_t n) {
  float x[BLOCK_SUM], y[BLOCK_SUM];
  double sum = 0;
  for (int64_t i = 0; i < n; i += BLOCK_SUM) {
    int64_t count = n - i > BLOCK_SUM ? BLOCK_SUM : n - i;
    for (int64_t j = 0; j < count; j++) x[j] = half_to_float(a[i + j]);
    if (b) for (int64_t j = 0; j < count; j++) y[j] = half_to_float(b[i + j]);
    sum += sum_float32(x, b ? y : NULL, count);
  }
  return sum;
}
#ifdef __x86_64__
__attribute__((target("avx2"))) static void halves_of_avx2(const int32_t *a, const int32_t *b, int64_t n, int64_t *high, int64_t *low) {
  halves_of(a, b, n, high, low);
}
__attribute__((target("avx2"))) static double add_halves_avx2(const uint16_t *a, const uint16_t *b, int64_t n) {
  return add_halves(a, b, n);
}
#define AVX2(CALL, ELSE) (has_avx2() ? CALL : ELSE)
#else
#define AVX2(CALL, ELSE) ELSE
#endif
int64_t zs_dot_int32(const ZArray *a, const ZArray *b, _Bool check, ZAt at) {
  same_length(a, b, at);
  const int32_t *x = (const int32_t *)a->data, *y = (const int32_t *)b->data;
  int64_t high, low;
  AVX2(halves_of_avx2(x, y, a->len, &high, &low), halves_of(x, y, a->len, &high, &low));
  if (check && high != (int32_t)high) zs_fail_overflow(at);
  return (int64_t)((uint64_t)high << 32 | (uint64_t)low);
}
static double sum_halves(const uint16_t *a, const uint16_t *b, int64_t n) {
  return AVX2(add_halves_avx2(a, b, n), add_halves(a, b, n));
}
double zs_sum_float16(const ZArray *a) { return sum_halves((const uint16_t *)a->data, NULL, a->len); }
double zs_dot_float16(const ZArray *a, const ZArray *b, ZAt at) {
  same_length(a, b, at);
  return sum_halves((const uint16_t *)a->data, (const uint16_t *)b->data, a->len);
}
static int64_t sum_int(const int64_t *a, const int64_t *b, int64_t n, _Bool check, ZAt at) {
  uint64_t wrapped = 0;
  if (!check) {
    for (int64_t i = 0; i < n; i++) wrapped += (uint64_t)a[i] * (b ? (uint64_t)b[i] : 1);
    return (int64_t)wrapped;
  }
  int64_t sum = 0;
  for (int64_t i = 0; i < n; i++) {
    int64_t x = a[i];
    if (__builtin_expect((b && __builtin_mul_overflow(x, b[i], &x)) || __builtin_add_overflow(sum, x, &sum), 0)) zs_fail_overflow(at);
  }
  return sum;
}
int64_t zs_sum_int(const ZArray *a, _Bool check, ZAt at) {
  return sum_int((const int64_t *)a->data, NULL, a->len, check, at);
}
int64_t zs_dot_int(const ZArray *a, const ZArray *b, _Bool check, ZAt at) {
  same_length(a, b, at);
  return sum_int((const int64_t *)a->data, (const int64_t *)b->data, a->len, check, at);
}

// ---- output ----------------------------------------------------------------

void zs_print_str(const ZStr *s) { put(s->ptr, (size_t)s->len); }
void zs_print_int(int64_t v) {
  char b[24], *p = fmt_int(b + 24, v);
  put(p, (size_t)(b + 24 - p));
}
void zs_print_float(double v) {
  char b[400];
  put(b, (size_t)fmt_float(b, v, 0));
}
void zs_print_float32(float v) {
  char b[400];
  put(b, (size_t)fmt_float(b, v, 1));
}
void zs_print_char(int32_t c) {
  char b = (char)c;
  put(&b, 1);
}

// ---- mathematics -----------------------------------------------------------

int64_t zs_power(int64_t x, int64_t n, _Bool checked, ZAt at) {
  if (n < 0) fail_power(n, at);
  int64_t out = 1;
  _Bool over = 0;
  for (;;) {
    if (n & 1) over |= __builtin_mul_overflow(out, x, &out);
    if (!(n >>= 1)) break;
    over |= __builtin_mul_overflow(x, x, &x);
  }
  if (over && checked) zs_fail_overflow(at);
  return out;
}

static uint64_t distance(int64_t x) { return x < 0 ? -(uint64_t)x : (uint64_t)x; }
int64_t zs_gcd(int64_t a, int64_t b, ZAt at) {
  uint64_t x = distance(a), y = distance(b);
  while (y) {
    uint64_t left = x % y;
    x = y, y = left;
  }
  if (x > INT64_MAX) zs_fail_overflow(at);
  return (int64_t)x;
}
int64_t zs_lcm(int64_t a, int64_t b, ZAt at) {
  if (!a || !b) return 0;
  uint64_t x = distance(a), y = distance(b), part = x, left = y;
  while (left) {
    uint64_t next = part % left;
    part = left, left = next;
  }
  int64_t out;
  if (__builtin_mul_overflow(x / part, y, &out)) zs_fail_overflow(at);
  return out;
}

// Those of the C libraries can be wrong by one digit, even for the cube of a
// whole number. This is the last step of FreeBSD's, which is right for them.
double cbrt(double);
double zs_cbrt(double x) {
  double near = cbrt(x);
  if (near == 0 || near - near != 0) return near;
  uint64_t bits;
  __builtin_memcpy(&bits, &near, 8);
  bits = (bits + 0x80000000) & 0xffffffffc0000000; // its square has no rounding
  __builtin_memcpy(&near, &bits, 8);
  double other = x / (near * near);
  return near + near * ((other - near) / (near + near + other));
}

// From 0, included, to 1, excluded. Each thread has its own sequence.
double zs_random(void) {
  static _Thread_local uint64_t state;
  if (!state) state = any_number() | 1;
  uint64_t x = state += K0 | 1; // splitmix64
  x = (x ^ x >> 30) * 0xbf58476d1ce4e5b9;
  x = (x ^ x >> 27) * 0x94d049bb133111eb;
  return (double)((x ^ x >> 31) >> 11) * 0x1p-53;
}
