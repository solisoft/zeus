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

// The files of the program, and how many lines come before each: a line number
// counts from the first line of the first file. A null name ends the table.
typedef struct { const char *name; int32_t before; } ZFile;
extern const ZFile zs_files[] __attribute__((visibility("hidden")));

static const ZFile *file_of(int32_t line) {
  const ZFile *file = zs_files;
  while (file[1].name && line > file[1].before) file++;
  return file;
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
    *to = (ZFailure){{"out of memory", 13}, f.line, f.col, 0};
    ZMessage place = {.len = 0};
    if (g->shown && !f.thrown && f.line) {
      const ZFile *file = file_of(f.line);
      SAY(&place, " at "), say(&place, file->name, length(file->name));
      SAY(&place, ":"), say_int(&place, f.line - file->before), SAY(&place, ":"), say_int(&place, f.col);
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
_Noreturn __attribute__((cold)) void zs_fail(int32_t line, int32_t col, const char *msg) {
  fail((ZFailure){{msg, (int64_t)length(msg)}, line, col, 0});
}
_Noreturn __attribute__((cold)) void zs_fail_user(const ZStr *s, int32_t line, int32_t col) {
  fail((ZFailure){*s, line, col, 1});
}
// After a `finally`.
_Noreturn __attribute__((cold)) void zs_fail_again(const ZFailure *f) { fail(*f); }

// Runs the body of a `try`, and answers how it ended.
typedef int32_t ZBody(void *env);
enum { FAILED = -1 };

_Noreturn __attribute__((cold)) void zs_fail_index(int64_t i, int64_t len, int32_t line, int32_t col) {
  ZMessage m = {.len = 0};
  SAY(&m, "index "), say_int(&m, i), SAY(&m, " is out of bounds (length "), say_int(&m, len), SAY(&m, ")");
  zs_fail(line, col, m.text);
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
  ZMessage m = {.len = 0};
  SAY(&m, "the key "), say_int(&m, key), SAY(&m, " is not in the hash");
  zs_fail(line, col, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_key_str(const ZStr *key, int32_t line, int32_t col) {
  ZMessage m = {.len = 0};
  SAY(&m, "the key \""), say(&m, key->ptr, key->len > 60 ? 60 : (size_t)key->len);
  if (key->len > 60) SAY(&m, "…");
  SAY(&m, "\" is not in the hash");
  zs_fail(line, col, m.text);
}
_Noreturn __attribute__((cold)) void zs_fail_walk(int32_t line, int32_t col) {
  zs_fail(line, col, "a key was added to the hash during a loop over it");
}

// ---- arenas ----------------------------------------------------------------

#define BLOCK (64 * 1024)
#define BLOCK_MAX (8 * 1024 * 1024)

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
    if (b->size == BLOCK && !z_spare) z_spare = b;
    else free(b);
    b = prev;
  }
  z_top = a->outer;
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
  if (sizeof(size_t) < 8 && bytes > INT32_MAX) zs_fail(0, 0, "out of memory");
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
  int64_t old = (x->cap * elem + 15) & ~15ll, new = (cap * elem + 15) & ~15ll;
  if (x->data + old == a->ptr && a->end - x->data >= new) {
    a->ptr = x->data + new; // The last thing allocated grows where it is.
  } else {
    char *p = zs_alloc(a, new);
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
  if (h->live > h->cap / 4 * 3 || !h->cap) {
    int64_t slots = h->cap ? (h->mask + 1) * 2 : 16;
    if (slots > (int64_t)1 << 32) zs_fail(0, 0, "this hash is too large");
    // Both first: without memory, the hash stays as it was.
    uint64_t *index = zs_alloc(h->arena, slots * 8);
    h->entries = zs_alloc(h->arena, slots / 8 * 5 * size);
    h->index = index;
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

// The shortest digits that read back as `v`, which is not 0, and among those the
// closest: Raffaello Giulietti's Schubfach. The value is c times 2 to the q, and
// `near` says that the number below is twice as close as the one above.
typedef struct { uint64_t digits; int exp; } ZDigits;
static uint64_t times_odd(const uint64_t *g, uint64_t c) {
  uint64_t rest, low, carry = wide(g[1], c, &rest), high = wide(g[0], c, &low);
  low += carry;
  return (high + (low < carry)) | (low > 1);
}
static ZDigits shortest(uint64_t c, int q, int near) {
  int k = (q * 1262611 - (near ? 524031 : 0)) >> 22; // the power of ten below
  int h = q + ((-k * 1741647) >> 19) + 1;
  const uint64_t *g = powers[292 - k];
  uint64_t odd = c & 1;
  uint64_t low = times_odd(g, (4 * c - 2 + (uint64_t)near) << h) + odd;
  uint64_t mid = times_odd(g, 4 * c << h), high = times_odd(g, (4 * c + 2) << h) - odd;
  uint64_t s = mid / 4, t = s / 10;
  if (t) {
    int below = low <= 40 * t, above = 40 * t + 40 <= high;
    if (below != above) return (ZDigits){t + (uint64_t)above, k + 1};
  }
  int below = low <= 4 * s, above = 4 * s + 4 <= high;
  if (below != above) return (ZDigits){s + (uint64_t)above, k};
  return (ZDigits){s + (mid > 4 * s + 2 || (mid == 4 * s + 2 && s & 1)), k};
}

// Never with an exponent: what Soli prints. A Float32 needs fewer digits, so it
// says so.
static int fmt_float(char *out, double v, int single) {
  uint64_t bits, c;
  char *w = out;
  int q, near;
  memcpy(&bits, &v, 8);
  if (v != v) return memcpy(out, "NaN", 3), 3;
  if (bits >> 63) *w++ = '-', v = -v;
  if (v > (single ? 0x1.fffffep127 : 0x1.fffffffffffffp1023)) return memcpy(w, "inf", 3), (int)(w - out) + 3;
  if (v < (single ? 1e7 : 1e15) && v == (double)(int64_t)v) {
    char b[24], *p = fmt_int(b + 24, (int64_t)v);
    memcpy(w, p, (size_t)(b + 24 - p));
    return (int)(w - out + (b + 24 - p));
  }
  if (single) {
    uint32_t half;
    float f = (float)v;
    memcpy(&half, &f, 4);
    int e = (int)(half >> 23);
    c = half & 0x7fffff;
    near = !c && e > 1;
    q = (e ? c |= 1 << 23, e : 1) - 150;
  } else {
    int e = (int)(bits >> 52 & 0x7ff);
    c = bits & 0xfffffffffffff;
    near = !c && e > 1;
    q = (e ? c |= 1ull << 52, e : 1) - 1075;
  }
  ZDigits d = shortest(c, q, near);
  while (d.digits % 10 == 0) d.digits /= 10, d.exp++;
  char b[24], *p = fmt_int(b + 24, (int64_t)d.digits);
  int n = (int)(b + 24 - p), whole = n + d.exp; // the digits before the point
  if (whole <= 0) {
    *w++ = '0';
    *w++ = '.';
    for (; whole < 0; whole++) *w++ = '0';
    memcpy(w, p, (size_t)n);
    return (int)(w - out) + n;
  }
  for (int i = 0; i < n || i < whole; i++) {
    if (i == whole) *w++ = '.';
    *w++ = i < n ? p[i] : '0';
  }
  return (int)(w - out);
}

static ZStr copy(ZArena *a, const char *s, int n) {
  char *p = zs_alloc(a, n);
  memcpy(p, s, (size_t)n);
  return (ZStr){p, n};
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
    return __builtin_cpu_supports("avx2") ? NAME##_avx2(a, b, n) : NAME(a, b, n); \
  }
#else
#define WIDER(NAME, T) static double NAME##_any(const T *a, const T *b, int64_t n) { return NAME(a, b, n); }
#endif
WIDER(sum_float, double)
WIDER(sum_float32, float)

static void same_length(const ZArray *a, const ZArray *b, int32_t line, int32_t col) {
  if (a->len == b->len) return;
  ZMessage m = {.len = 0};
  SAY(&m, "`dot` needs two arrays of the same length, and these have "), say_int(&m, a->len);
  SAY(&m, " and "), say_int(&m, b->len);
  zs_fail(line, col, m.text);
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
static int64_t sum_int(const int64_t *a, const int64_t *b, int64_t n, _Bool check, int32_t line, int32_t col) {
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
int64_t zs_sum_int(const ZArray *a, _Bool check, int32_t line, int32_t col) {
  return sum_int((const int64_t *)a->data, NULL, a->len, check, line, col);
}
int64_t zs_dot_int(const ZArray *a, const ZArray *b, _Bool check, int32_t line, int32_t col) {
  same_length(a, b, line, col);
  return sum_int((const int64_t *)a->data, (const int64_t *)b->data, a->len, check, line, col);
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

