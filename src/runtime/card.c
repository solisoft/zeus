// `gpu for`: what the graphics card holds. It does one thing at a time, that one
// thread asks for: a worker does it in a browser, and `vulkan.c` elsewhere.
//
// An array stays on the card after a loop: the next one finds it there. The
// compiler says when the cores are about to touch one (`zs_card_touch`), and
// only then does it come back.
enum { PLACES = 1024, USES = 64, KERNELS = 256 };
// The side of a tile, and with how many of them a loop does as well without.
enum { TILE = 4, FEW = 1024 };
enum { SEND = 1, WRITE = 2, SAVE = 4, BRING = 8, BLANK = 16 }; // what to do with an array

// An array on the card.
typedef struct {
  uintptr_t at, size; // where it is in this memory: 0 when the place is free
  int32_t ahead;     // only the card has what the last loop wrote
  int16_t unread;    // it came back with the loop, and nothing has read it yet
  int16_t kept;      // it is in what the library keeps, and can stay after a call
  int32_t kernel, nth;
  uint32_t used;
  uintptr_t room;    // the size of the last array that was there
} ZThere;
_Static_assert(sizeof(void *) == 8 || sizeof(ZThere) == 32, "wasm.js reads this table 8 numbers at a time");

static struct {
  _Atomic int state;
  int32_t kernel;    // or -1, only to bring arrays back
  uint32_t *numbers; // what the code of the card calls `u`
  int32_t count;     // of `uses`
  int32_t sure;      // the loop cannot fail: the program does not have to wait
  int32_t ran, given_back;
  int32_t uses[USES][2]; // a place, and what to do with it
  ZThere places[PLACES];
} z_card;
static uint32_t z_time;
static int32_t z_there; // the places that had an array, now or before
// The arrays that the cores read after a loop each time: they come with it.
static uint32_t z_soon[KERNELS];

// A loop that comes back to the cores each time is not worth another try soon:
// how many times in a row it did, and how many turns of the program it waits.
static struct { uint8_t wrong, waits; } z_tries[KERNELS];

// Is there a card for this thread, that has the code of the loop? It keeps the
// card until `free_card`.
static int32_t take_card(int32_t kernel);
static void free_card(void);
// Is it there? The first time, this waits for it as the first loop does.
static int32_t has_card(void);
// Does what `z_card` says, and answers whether all went well. The arrays are as
// before when it does not.
static int32_t ask(int32_t kernel);

static int32_t shares(const ZThere *p, uintptr_t at, uintptr_t size) {
  return p->at && p->at < at + size && at < p->at + p->size;
}
static void forget(ZThere *p) {
  *p = (ZThere){.room = p->room};
  z_held--;
}

// This memory is free again: nothing in it has to come back.
static void let_go(const void *from, size_t size) {
  for (ZThere *p = z_card.places; p < z_card.places + z_there; p++)
    if (shares(p, (uintptr_t)from, size)) forget(p);
}

// Brings back what only the card has of this memory, and not what the library
// keeps when it can `stay`.
static void bring_some(uintptr_t at, uintptr_t size, int32_t stay) {
  for (int more = 1; more;) {
    more = z_card.count = 0;
    for (int32_t i = 0; i < z_there; i++) {
      ZThere *p = &z_card.places[i];
      if (!shares(p, at, size) || (stay && p->kept)) continue;
      p->unread = 0;
      if (!p->ahead) continue;
      if (z_card.count == USES) {
        more = 1;
        break;
      }
      p->ahead = 0;
      if (p->kernel < KERNELS && p->nth < 32) z_soon[p->kernel] |= 1u << p->nth;
      int32_t *use = z_card.uses[z_card.count++];
      use[0] = i, use[1] = BRING;
    }
    if (!z_card.count) return;
    // The cores often look at several arrays: the small ones come with it.
    uintptr_t left = 1 << 20;
    for (int32_t i = 0; i < z_there && z_card.count < USES; i++) {
      ZThere *p = &z_card.places[i];
      if (!p->ahead || p->size > left || (stay && p->kept)) continue;
      left -= p->size;
      p->ahead = 0;
      int32_t *use = z_card.uses[z_card.count++];
      use[0] = i, use[1] = BRING;
    }
    if (!ask(-1)) {
      atomic_store(&z_spoiled, 1);
      zs_fail(0, "the graphics card stopped, and what it computed is lost");
    }
  }
}
static void bring(uintptr_t at, uintptr_t size) { bring_some(at, size, 0); }

// The cores are about to read or write an array.
void zs_card_touch(const ZArray *xs, int64_t item, int32_t writes) {
  if (!z_held || !xs || !xs->len) return;
  uintptr_t size = (uintptr_t)(xs->len * item);
  bring((uintptr_t)xs->data, size);
  if (writes) let_go(xs->data, size);
}
// The cores are about to read any of them.
void zs_card_look(void) {
  if (z_held) bring(1, UINTPTR_MAX - 1);
}
// The cores are about to touch anything.
void zs_card_back(void) {
  if (z_held) {
    zs_card_look();
    let_go((void *)1, UINTPTR_MAX - 1);
  }
  free_card();
}
// A call ends. Its host is about to touch its own arrays, and those of the library
// stay for the next call.
void zs_card_leave(void) {
  if (z_held) {
    for (ZThere *p = z_card.places; z_keeping && p < z_card.places + z_there; p++)
      if (p->at && !p->kept) p->kept = is_kept(p->at);
    bring_some(1, UINTPTR_MAX - 1, 1);
    for (ZThere *p = z_card.places; p < z_card.places + z_there; p++)
      if (p->at && !p->kept) forget(p);
  }
  free_card();
}

static ZThere *place_for(uintptr_t at, uintptr_t size) {
  // One that had an array of this size still has its memory there. If none did,
  // it is a new one while few are free, then any that is free, then the one that
  // no loop has used for the longest time.
  ZThere *same = NULL, *none = NULL, *old = NULL;
  int32_t nothing = 0;
  for (ZThere *p = z_card.places; p < z_card.places + z_there; p++) {
    if (p->at == at && p->size == size) return p;
    if (!p->at && p->room == size) same = p;
    if (!p->at) none = p, nothing++;
    if (p->at && p->used != z_time && (!old || p->used < old->used)) old = p;
  }
  ZThere *best = same ? same : none ? none : old;
  if (!same && nothing < 32 && z_there < PLACES) best = &z_card.places[z_there++];
  if (best->at) {
    bring(best->at, best->size);
    forget(best);
  }
  *best = (ZThere){.at = at, .size = size, .room = size};
  z_held++;
  return best;
}

_Bool zs_card_ready(void) { return !z_inside && has_card(); }

// Another loop does the same as this one without tiles, for when there are few.
static int32_t which(int32_t kernel, uint32_t *u) {
  int32_t small = kernel >> 16;
  uint64_t down = ((uint64_t)u[1] + TILE - 1) / TILE, across = ((uint64_t)u[4] + TILE - 1) / TILE;
  kernel &= 0xffff;
  if (!small || small >= KERNELS || down * across >= FEW) return kernel;
  if (u[2]) {
    // Tables: it has a turn for each of their rows, which should not be long.
    if (down * across * u[2] >= FEW || u[4] > 2 * TILE) return kernel;
    u[3] = u[0], u[4] = u[1], u[0] = 0, u[1] = u[2], u[2] = 0;
  }
  return small;
}

// Did the card run the loop? If not, nothing has changed, and the cores do it.
// Each array has its address, its size in bytes, and 1 if the loop writes it, or
// 3 if it writes all of it and does not read it. When it is `sure`, the loop
// cannot fail: the next one can go before this one has ended.
int32_t zs_card(int32_t kernel, uint32_t *numbers, int64_t (*arrays)[3], int32_t count, int32_t sure) {
  kernel = which(kernel, numbers);
  if (z_inside || count > USES / 2 || kernel >= KERNELS || !take_card(kernel)) return 0;
  if (z_tries[kernel].waits) return z_tries[kernel].waits--, 0;
  // Two names for the same numbers would be two copies there.
  for (int32_t i = 0; i < count; i++)
    for (int32_t j = 0; j < count; j++)
      if (i != j && arrays[i][2] && arrays[i][0] < arrays[j][0] + arrays[j][1] && arrays[j][0] < arrays[i][0] + arrays[i][1])
        return 0;
  z_time++;
  int32_t uses[USES][2];
  for (int32_t i = 0; i < count; i++) {
    uintptr_t at = (uintptr_t)arrays[i][0], size = (uintptr_t)arrays[i][1];
    int32_t writes = arrays[i][2] != 0, all = arrays[i][2] == 3;
    if (!size) at = (uintptr_t)i + 1; // it has no address of its own
    // A part of an array that is there, or an array with one of its parts.
    for (ZThere *p = z_card.places; p < z_card.places + z_there; p++) {
      if (!shares(p, at, size) || (p->at == at && p->size == size)) continue;
      if (p->ahead) bring(p->at, p->size);
      if (writes) forget(p);
    }
    ZThere *p = place_for(at, size);
    int32_t sends = !p->used; // it is new there
    p->used = z_time;
    uses[i][0] = (int32_t)(p - z_card.places);
    uses[i][1] = (sends ? (all ? SEND | BLANK : SEND) : 0) | (writes ? WRITE : 0) | (writes && p->ahead && !sure ? SAVE : 0);
    if (!writes) continue;
    uint32_t bit = i < 32 && kernel < KERNELS ? 1u << i : 0;
    // It came back for nothing the last time.
    if (p->unread && p->kernel < KERNELS && p->nth < 32) z_soon[p->kernel] &= ~(1u << p->nth);
    if (bit && z_soon[kernel] & bit) uses[i][1] |= BRING;
  }
  memcpy(z_card.uses, uses, sizeof uses);
  z_card.numbers = numbers, z_card.count = count, z_card.sure = sure;
  int32_t ran = ask(kernel);
  for (int32_t i = 0; i < count; i++) {
    ZThere *p = &z_card.places[uses[i][0]];
    int32_t how = uses[i][1];
    if (ran && how & WRITE) {
      p->unread = (how & BRING) != 0;
      p->ahead = !p->unread;
      p->kernel = kernel, p->nth = i;
    }
    // What was only there is as it was before the loop, the rest is not sure.
    if (!p->size || (!ran && how & (SEND | WRITE) && !p->ahead)) forget(p);
  }
  if (ran) {
    z_card.ran++;
    z_tries[kernel].wrong = 0;
  } else {
    z_card.given_back++;
    if (++z_tries[kernel].wrong > 7) z_tries[kernel].wrong = 7;
    z_tries[kernel].waits = (uint8_t)((1 << z_tries[kernel].wrong) - 2);
  }
  return ran;
}
