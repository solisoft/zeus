// What a library keeps from one call to the next. Each value has an arena that
// stays, which the first call that needs it fills.
typedef struct ZKeep {
  ZArena arena; // it comes first: see `make_kept` in the compiler
  struct ZKeep *next;
  int64_t ready;
} ZKeep;

static ZKeep *z_kept; // those that are ready
// A graphics card stopped with a part of them: the next call makes them again.
static _Atomic int z_spoiled;

int32_t zs_keep_open(ZKeep *k) {
  if (k->ready) return 0;
  zs_arena_open(&k->arena); // a failure closes it as any other
  return 1;
}
void zs_keep_done(ZKeep *k) {
  z_top = k->arena.outer;
  k->arena.outer = NULL;
  k->ready = 1;
  k->next = z_kept, z_kept = k;
}

static void forget_kept(void) {
  for (; z_kept; z_kept = z_kept->next) {
    ZArena *top = z_top;
    zs_arena_close(&z_kept->arena);
    z_top = top;
    z_kept->ready = 0;
  }
}

// Is this address in what they have?
static int is_kept(uintptr_t at) {
  for (const ZKeep *k = z_kept; k; k = k->next)
    for (const ZBlock *b = k->arena.blocks; b; b = b->prev)
      if (at - (uintptr_t)b < b->size) return 1;
  return 0;
}
