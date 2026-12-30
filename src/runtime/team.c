// Parallel loops: how several threads share the turns. `native.c` and `wasm.c`
// say what a thread is.

// A loop inside a parallel one runs on the core of its turn.
static _Thread_local int z_inside;
// A failure in a turn is not reported before all of them end. It goes there,
// with its text in `z_error`.
static _Thread_local ZFailure *z_failure;

// How much of a text goes in `room` bytes, without a part of a character.
static int cut(ZStr s, int room) {
  if (s.len <= room) return (int)s.len;
  while (room && (s.ptr[room] & 0xC0) == 0x80) room--;
  return room;
}
_Noreturn static void leave_turn(const ZFailure *f) {
  int size = cut(f->message, sizeof z_error);
  memcpy(z_error, f->message.ptr, (size_t)size);
  *z_failure = (ZFailure){{z_error, size}, f->at, f->thrown};
  close_to(z_guard->top);
  jump(z_guard);
}

// The turns go to the threads in parts, in order.
typedef struct {
  ZTurns *run;
  void **env;
  int64_t from;
  uint64_t turns, size;  // of the loop, and of a part
  _Atomic uint64_t next; // the first part that nobody took
  _Atomic uint64_t end;  // the first part that failed, or the number of parts
  ZLock *lock;
  char error[512];
  ZFailure failure;
} ZLoop;

typedef struct { ZLoop *loop; uint64_t part; } ZPart;
static int32_t run_part(void *env) {
  ZPart *p = env;
  ZLoop *l = p->loop;
  uint64_t first = p->part * l->size, left = l->turns - first;
  run_turns(l->run, l->env, l->from, first, left < l->size ? left : l->size);
  return 0;
}
// Every part before one that failed runs to its end, so the error is always the
// first one, the same as without `parallel`.
static void take_parts(ZLoop *l) {
  see_memory(); // the loop uses what the first thread made
  ZFailure failure, *before = z_failure;
  z_failure = &failure;
  z_inside = 1;
  for (;;) {
    ZPart part = {l, atomic_fetch_add(&l->next, 1)};
    if (part.part >= atomic_load(&l->end)) break;
    ZGuard guard = {.top = z_top, .to = &failure, .outer = z_guard};
    if (attempt(&guard, run_part, &part) != FAILED) continue;
    lock(l->lock);
    if (part.part < atomic_load(&l->end)) {
      atomic_store(&l->end, part.part);
      memcpy(l->error, failure.message.ptr, (size_t)failure.message.len);
      l->failure = failure;
    }
    unlock(l->lock);
  }
  z_inside = 0;
  z_failure = before;
}

// The threads that help the first one. Between two loops they stay awake for a
// moment, as starting the next one is then a matter of nanoseconds, and sleep
// after that.
//
// `door` is the number of the loop, times 2^16, then OPEN while a helper can
// come in, then how many are in. The first thread closes it when no part is
// left, and waits only for those that are in.
enum { CORES = 256, OPEN = 1 << 15, INSIDE = OPEN - 1, AWAKE = 50000 };
typedef struct {
  _Atomic uint64_t door;
  _Atomic int places, asleep, waiting, stop;
  int count;
  ZLock lock;
  ZBell work, done;
  ZLoop loop;
  ZThread threads[CORES];
} ZTeam;

// One team stays for the next loops.
static ZTeam z_team = {.lock = LOCK_READY, .work = BELL_READY, .done = BELL_READY};

// How many threads there can be, a team that no loop has, `count` helpers for
// it if they are not there yet, and its end of work.
static int cores(void);
static ZTeam *take_team(void);
static void hire(ZTeam *t, int count);
static void leave_team(ZTeam *t);
static int far(void);           // it takes milliseconds to start them
static int worth(int64_t work); // is this many nanoseconds enough for them?

// Waits for a loop after number `seen`. 0 is the end.
static uint64_t next_loop(ZTeam *t, uint64_t seen) {
  int64_t until = nanoseconds() + AWAKE;
  for (uint32_t i = 1;; i++) {
    uint64_t door = atomic_load(&t->door);
    if (atomic_load(&t->stop)) return 0;
    if (door >> 16 != seen) return door;
    breathe();
    if (i % 64 == 0 && nanoseconds() > until) break;
  }
  lock(&t->lock);
  atomic_fetch_add(&t->asleep, 1);
  while (atomic_load(&t->door) >> 16 == seen && !atomic_load(&t->stop)) wait_bell(&t->work, &t->lock);
  atomic_fetch_sub(&t->asleep, 1);
  unlock(&t->lock);
  return atomic_load(&t->stop) ? 0 : atomic_load(&t->door);
}
// A helper touches what is of its own thread only in a loop: the first time may
// wait for the lock that a system holds while it unloads this library.
static void *helper(void *team) {
  ZTeam *t = team;
  uint64_t seen = 0, door;
  int used = 0;
  while ((door = next_loop(t, seen))) {
    seen = door >> 16;
    while (door >> 16 == seen && door & OPEN && (int)(door & INSIDE) < atomic_load(&t->places)) {
      if (!atomic_compare_exchange_weak(&t->door, &door, door + 1)) continue;
      used = 1;
      take_parts(&t->loop);
      if ((atomic_fetch_sub(&t->door, 1) & (OPEN | INSIDE)) == 1 && atomic_load(&t->waiting)) {
        lock(&t->lock);
        ring(&t->done);
        unlock(&t->lock);
      }
      break;
    }
  }
  if (used) {
    free(z_spare);
    z_spare = NULL;
  }
  return NULL;
}

// With many turns, the time of the first ones tells whether helpers are worth it.
// Answers how many ran, and leaves 1 thread if they are not.
static uint64_t first_turns(ZTurns *run, void **env, int64_t from, uint64_t turns, int *threads) {
  if (turns < 1024 && !far()) return 0;
  int64_t start = nanoseconds(), spent;
  uint64_t first = 0, some = turns < 1024 ? 1 : turns / 1024;
  do {
    run_turns(run, env, from, first, some);
    first += some, some = first;
    spent = nanoseconds() - start;
  } while (spent < TICK && first < turns / 4);
  if (!worth(spent * (int64_t)(turns / first))) *threads = 1;
  return first;
}

void zs_parallel(ZTurns *run, void **env, int64_t from, int64_t to, int32_t inclusive) {
  if (inclusive ? to < from : to <= from) return;
  uint64_t turns = (uint64_t)to - (uint64_t)from + (uint64_t)inclusive, first = 0;
  int threads = z_inside ? 1 : cores();
  if ((uint64_t)threads > turns) threads = (int)turns;
  if (threads > 1) first = first_turns(run, env, from, turns, &threads);
  if (threads == 1) return run_turns(run, env, from, first, turns - first);

  ZTeam *t = take_team();
  ZLoop *l = &t->loop;
  l->lock = &t->lock;
  l->run = run, l->env = env, l->from = (int64_t)((uint64_t)from + first), l->turns = turns - first;
  uint64_t parts = (uint64_t)threads * 32;
  l->size = l->turns / parts + (l->turns % parts != 0);
  uint64_t count = (l->turns - 1) / l->size + 1;
  atomic_store(&l->next, 0);
  atomic_store(&l->end, count);
  atomic_store(&t->places, threads - 1);
  atomic_store(&t->door, ((atomic_load(&t->door) >> 16) + 1) << 16 | OPEN);
  if (atomic_load(&t->asleep)) {
    lock(&t->lock);
    ring_all(&t->work);
    unlock(&t->lock);
  }
  hire(t, threads - 1);
  take_parts(l);
  uint64_t door = atomic_fetch_and(&t->door, ~(uint64_t)OPEN);
  for (int i = 0; i < 2000 && door & INSIDE; i++) breathe(), door = atomic_load(&t->door);
  if (door & INSIDE) {
    lock(&t->lock);
    atomic_store(&t->waiting, 1);
    while (atomic_load(&t->door) & INSIDE) wait_bell(&t->done, &t->lock);
    atomic_store(&t->waiting, 0);
    unlock(&t->lock);
  }
  ZFailure failure = l->failure;
  int failed = atomic_load(&l->end) != count;
  char error[sizeof l->error];
  if (failed) memcpy(error, l->error, sizeof error);
  leave_team(t);
  if (failed) {
    failure.message.ptr = error;
    fail(failure);
  }
}
