// Calls a library on stacks that are not the thread's own, as a server that
// runs each request on a coroutine does. A signal handler has such a stack in
// every C library of Linux.
#include <dlfcn.h>
#include <signal.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <time.h>

enum { PAGE = 4096, STACKS = 100 };
static int32_t (*down)(int64_t, int64_t *);
static int32_t (*each)(int64_t, int64_t *);
static const char *(*error)(void);

static void stop(const char *why) {
  puts(why);
  exit(1);
}
static void call(int number) {
  (void)number;
  int64_t got = 0;
  if (down(100, &got) || got != 100) stop("a short recursion fails");
  if (!down(1000000000, &got)) stop("a recursion has no end");
  if (!strstr(error(), "too many nested calls")) stop(error());
  if (down(100, &got) || got != 100) stop("the call after an error fails");
  if (each(1000000000, &got) || got != -4) stop("an error is lost in a parallel loop");
}
// One that is deeper than the first limit, on a stack that has room for it.
static void call_deep(int number) {
  (void)number;
  int64_t got = 0;
  if (down(5000, &got) || got != 5000) stop("a recursion stops too early");
}
static double now(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (double)t.tv_sec * 1e9 + (double)t.tv_nsec;
}
// What a call costs on this stack once it is known.
static void measure(int number) {
  (void)number;
  int64_t got;
  double start = now();
  for (int i = 0; i < 1000000; i++) down(1, &got);
  printf("%.1f ns for each call\n", (now() - start) / 1e6);
}
static void on(void *stack, size_t size, void (*run)(int)) {
  stack_t s = {.ss_sp = stack, .ss_size = size};
  struct sigaction a = {.sa_handler = run, .sa_flags = SA_ONSTACK};
  if (sigaltstack(&s, NULL) || sigaction(SIGUSR1, &a, NULL) || raise(SIGUSR1)) stop("no signal");
}

int main(int count, char **arguments) {
  if (count < 2) return 1;
  void *library = dlopen(arguments[1], RTLD_NOW | RTLD_LOCAL);
  if (!library) stop(dlerror());
  *(void **)&down = dlsym(library, "stacks_down");
  *(void **)&each = dlsym(library, "stacks_each");
  *(void **)&error = dlsym(library, "stacks_error");

  // The page below each stack refuses to be written: a crash, and not a pass,
  // when a limit is wrong. Every third one is given back to the system.
  for (int i = 0; i < STACKS; i++) {
    size_t size = (size_t)(16 + i % 7 * 40) * PAGE;
    char *memory = mmap(NULL, size + PAGE, PROT_NONE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (memory == MAP_FAILED || mprotect(memory + PAGE, size, PROT_READ | PROT_WRITE)) stop("no memory");
    on(memory + PAGE, size, call);
    if (size == 256 * PAGE) on(memory + PAGE, size, call_deep);
    on(memory + PAGE, size, call);
    if (count > 2 && i == 0) on(memory + PAGE, size, measure);
    if (i % 3 == 0) munmap(memory, size + PAGE);
  }
  call(0);
  if (count > 2) measure(0);
  puts("stacks ok");
}
