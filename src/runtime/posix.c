// What Linux and macOS give to the runtime. `windows.c` has the same functions.
#include <dirent.h>
#include <dlfcn.h>
#include <errno.h>
#include <fcntl.h>
#include <pthread.h>
#ifdef __linux__
#include <sys/mman.h>
#endif
#include <sched.h>
#include <signal.h>
#include <spawn.h>
#ifdef __GLIBC__
#include <malloc.h>
#endif
#include <sys/resource.h>
#include <sys/stat.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>
#ifdef __linux__
#include <sys/syscall.h>
#else
#include <crt_externs.h>
#include <sys/random.h> // getentropy
#endif

static uint64_t any_number(void) {
  uint64_t n;
  return getentropy(&n, sizeof n) ? (uint64_t)time(NULL) ^ (uint64_t)(uintptr_t)&n : n;
}

// The stack of this thread, or nothing.
static ZRange find_stack(void) {
  ZRange r = {NULL, NULL};
#ifdef __APPLE__
  r.high = pthread_get_stackaddr_np(pthread_self());
  r.low = r.high - pthread_get_stacksize_np(pthread_self());
#else
  pthread_attr_t attr;
  void *start;
  size_t size;
  struct rlimit max;
  if (pthread_getattr_np(pthread_self(), &attr)) return r;
  if (!pthread_attr_getstack(&attr, &start, &size)) {
    // The first thread's stack grows up to a limit, and some C libraries give
    // the size it has now.
    if (syscall(SYS_gettid) == getpid() && !getrlimit(RLIMIT_STACK, &max) && max.rlim_cur != RLIM_INFINITY)
      start = (char *)start + size - max.rlim_cur, size = max.rlim_cur;
    r.low = start;
    r.high = r.low + size;
  }
  pthread_attr_destroy(&attr);
#endif
  return r;
}

// The memory around an address, or nothing. The lines of this file start with
// `7f00-7fff rw-p`, in hexadecimal.
static ZRange find_memory(const char *p) {
  uintptr_t ends[2] = {0, 0};
#ifdef __linux__
  char text[1024]; // there may be little room here
  int file = open("/proc/self/maps", O_RDONLY | O_CLOEXEC), part = 0;
  if (file < 0) return (ZRange){NULL, NULL};
  for (ssize_t n; part < 3 && (n = read(file, text, sizeof text)) > 0;) {
    for (ssize_t i = 0; i < n && part < 3; i++) {
      char c = text[i];
      if (c == '\n') part = 0, ends[0] = ends[1] = 0;
      else if (part == 2) continue;
      else if (c == '-') part = 1;
      else if (c == ' ') part = (uintptr_t)p >= ends[0] && (uintptr_t)p < ends[1] ? 3 : 2;
      else ends[part] = ends[part] << 4 | (uintptr_t)(c <= '9' ? c - '0' : c - 'a' + 10);
    }
  }
  close(file);
  if (part < 3) return (ZRange){NULL, NULL};
#else
  (void)p;
#endif
  return (ZRange){(char *)ends[0], (char *)ends[1]};
}

// The system gives new memory one page of 4 KB at a time, on the first write to
// each, which can take longer than filling it: for a large block, ask for pages
// of 2 MB. It is a wish, and the memory is as good without.
static void wish_large_pages(char *p, size_t size) {
#ifdef __linux__
  size_t huge = 2 << 20;
  if (size >= 2 * huge) {
    size_t skip = -(uintptr_t)p % huge;
    madvise(p + skip, (size - skip) / huge * huge, MADV_HUGEPAGE);
  }
#else
  (void)p, (void)size;
#endif
}

// An arena gives its blocks back when it ends. The C library would give the large
// ones to the system at once, and the next round of a loop would wait for new
// pages, which can take longer than its work. After some rounds, the C library
// raises its two limits by itself, up to these: a program starts with them.
static void keep_memory(void) {
#ifdef __GLIBC__
  mallopt(M_MMAP_THRESHOLD, 32 << 20);
  mallopt(M_TRIM_THRESHOLD, 64 << 20);
#endif
}

#ifdef __x86_64__
static int has_avx2(void) { return __builtin_cpu_supports("avx2"); }
#endif

// ---- threads ---------------------------------------------------------------

typedef pthread_mutex_t ZLock;
typedef pthread_cond_t ZBell;
typedef pthread_t ZThread;
#define LOCK_READY PTHREAD_MUTEX_INITIALIZER
#define BELL_READY PTHREAD_COND_INITIALIZER

static void new_lock(ZLock *l) { pthread_mutex_init(l, NULL); }
static void end_lock(ZLock *l) { pthread_mutex_destroy(l); }
static void lock(ZLock *l) { pthread_mutex_lock(l); }
static void unlock(ZLock *l) { pthread_mutex_unlock(l); }
static void new_bell(ZBell *b) { pthread_cond_init(b, NULL); }
static void end_bell(ZBell *b) { pthread_cond_destroy(b); }
static void wait_bell(ZBell *b, ZLock *l) { pthread_cond_wait(b, l); }
static void ring(ZBell *b) { pthread_cond_signal(b); }
static void ring_all(ZBell *b) { pthread_cond_broadcast(b); }

// Starts up to `count` threads, and says how many it did.
static int start_threads(ZThread *to, int count, void *(*work)(void *), void *with) {
  // Like the first thread: as much room to recurse, and no less.
  pthread_attr_t attr;
  struct rlimit stack;
  size_t room = 8 << 20;
  if (!getrlimit(RLIMIT_STACK, &stack) && stack.rlim_cur != RLIM_INFINITY && stack.rlim_cur > room) room = stack.rlim_cur;
  pthread_attr_init(&attr);
  pthread_attr_setstacksize(&attr, room);
  // A signal is for the threads of the host.
  sigset_t all, mask;
  sigfillset(&all);
  pthread_sigmask(SIG_SETMASK, &all, &mask);
  int n = 0;
  while (n < count && !pthread_create(&to[n], &attr, work, with)) n++;
  pthread_sigmask(SIG_SETMASK, &mask, NULL);
  pthread_attr_destroy(&attr);
  return n;
}
static void end_thread(ZThread t) { pthread_join(t, NULL); }
static void nap(void) { nanosleep(&(struct timespec){0, 50000}, NULL); }

// The library of the graphics card, that a system can be without.
static void *open_vulkan(void) {
#ifdef __APPLE__
  return NULL; // these cards have another one
#else
  return dlopen("libvulkan.so.1", RTLD_NOW | RTLD_LOCAL);
#endif
}
static void *find_function(void *library, const char *name) { return dlsym(library, name); }

// The threads of a loop stay for the next one, and go when the library does.
enum { KEEPS_THREADS = 1 };

static int count_cores(void) {
#ifdef __linux__
  cpu_set_t set;
  if (!sched_getaffinity(0, sizeof set, &set)) return CPU_COUNT(&set);
#endif
  return (int)sysconf(_SC_NPROCESSORS_ONLN);
}
static int64_t nanoseconds(void) {
  struct timespec t;
  clock_gettime(CLOCK_MONOTONIC, &t);
  return (int64_t)t.tv_sec * 1000000000 + t.tv_nsec;
}
double zs_clock(void) {
  struct timespec t;
  clock_gettime(CLOCK_REALTIME, &t);
  return (double)t.tv_sec + (double)t.tv_nsec / 1e9;
}

// ---- files -----------------------------------------------------------------

typedef struct stat ZAbout;

static int open_file(const char *path, int how, int mode) {
  int fd;
  do fd = open(path, how | O_CLOEXEC, (mode_t)mode); while (fd < 0 && errno == EINTR);
  return fd;
}
static int64_t read_part(int fd, char *to, size_t size) {
  ssize_t n;
  do n = read(fd, to, size); while (n < 0 && errno == EINTR);
  return n;
}
static int64_t write_part(int fd, const char *from, size_t size) {
  ssize_t n;
  do n = write(fd, from, size); while (n < 0 && errno == EINTR);
  return n;
}
static int close_file(int fd) { return close(fd); }
static int seek_file(int fd, int64_t to) { return lseek(fd, (off_t)to, SEEK_SET) < 0; }
static int about_open(int fd, ZAbout *about) { return fstat(fd, about); }
static int about_path(const char *path, ZAbout *about) { return stat(path, about); }
static int same_file(const ZAbout *a, const ZAbout *b) { return a->st_dev == b->st_dev && a->st_ino == b->st_ino; }
static int delete_file(const char *path) { return unlink(path); }
static int move_file(const char *path, const char *to) { return rename(path, to); }
static int make_folder(const char *path) { return mkdir(path, 0777); }

// What a system thinks of names: does `A` find `a`, and does `\\` separate them
// like `/`?
enum { FOLDS_NAMES = 0, TWO_SLASHES = 0 };

// The names in a folder, one after the other.
typedef DIR *ZFolder;
static int open_folder(ZFolder *f, const char *path) { return (*f = opendir(*path ? path : ".")) != NULL; }
// `folder` tells whether it is one, or is -1 when the system does not say.
static const char *next_name(ZFolder *f, int *folder) {
  struct dirent *one = readdir(*f);
  if (!one) return NULL;
  *folder = one->d_type == DT_UNKNOWN || one->d_type == DT_LNK ? -1 : one->d_type == DT_DIR;
  return one->d_name;
}
static void close_folder(ZFolder *f) { closedir(*f); }

// ---- input, environment and start ------------------------------------------

// A line with what ends it, or -1. The text is to `free`.
static int64_t read_line(char **text) {
  size_t room = 0;
  *text = NULL;
  return getline(text, &room, stdin);
}
static char *variable(const char *name) {
  char *v = getenv(name);
  return v ? strdup(v) : NULL;
}
// Runs a program to its end, and gives its exit code, or -1 when it cannot start.
// It has the input and the outputs of this one. A NULL ends its `count` words.
static int run_program(char **words, int count) {
  (void)count;
#ifdef __APPLE__
  char **around = *_NSGetEnviron(); // a library has no `environ`
#else
  extern char **environ;
  char **around = environ;
#endif
  pid_t id;
  int end, bad = posix_spawnp(&id, words[0], NULL, NULL, words, around);
  if (bad) return errno = bad, -1;
  while (waitpid(id, &end, 0) < 0)
    if (errno != EINTR) return -1;
  // As a shell counts.
  return WIFEXITED(end) ? WEXITSTATUS(end) : 128 + WTERMSIG(end);
}

#ifndef ZS_LIB
static int program(int count, char **arguments);
int main(int count, char **arguments) { return program(count, arguments); }
#endif
