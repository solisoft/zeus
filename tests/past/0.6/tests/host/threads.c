// The threads of parallel loops stay for the next call. This opens and closes
// the library many times, forks, and calls it from several threads.
#include <dirent.h>
#include <dlfcn.h>
#include <pthread.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/wait.h>
#include <unistd.h>

static int32_t (*work)(int64_t, int64_t, int64_t, int64_t *);
static int32_t (*fails)(int64_t, int64_t *);
static int64_t want;

static void stop(const char *why) {
  puts(why);
  exit(1);
}
static void *open_library(const char *path) {
  void *library = dlopen(path, RTLD_NOW | RTLD_LOCAL);
  if (!library) stop(dlerror());
  *(void **)&work = dlsym(library, "threads_work");
  *(void **)&fails = dlsym(library, "threads_fails");
  return library;
}
static void call(void) {
  int64_t got = 0;
  if (work(200, 100, 100, &got) || got != want) stop("a call gives another answer");
  if (!fails(100, &got)) stop("an error is lost");
}
static void *host(void *unused) {
  for (int i = 0; i < 100; i++) call();
  return unused;
}
#ifdef __linux__
static int others(void) {
  int count = -3; // `.`, `..` and this thread
  DIR *d = opendir("/proc/self/task");
  while (readdir(d)) count++;
  closedir(d);
  return count;
}
#endif

int main(int count, char **arguments) {
  if (count < 2) return 1;
  for (int i = 0; i < 200; i++) {
    void *library = open_library(arguments[1]);
    if (i == 0 && work(200, 100, 100, &want)) stop("the first call fails");
    call();
    dlclose(library);
#ifdef __linux__
    // The system takes a moment to forget a thread that has ended.
    for (int k = 0; dlopen(arguments[1], RTLD_NOW | RTLD_NOLOAD) == NULL && others() > 0; k++) {
      if (k == 2000) stop("threads are left behind");
      usleep(500);
    }
#endif
  }
  open_library(arguments[1]);
  pthread_t threads[4];
  for (int i = 0; i < 4; i++) pthread_create(&threads[i], NULL, host, NULL);
  for (int i = 0; i < 100; i++) {
    pid_t child = fork();
    if (!child) {
      call();
      _exit(0);
    }
    int status;
    waitpid(child, &status, 0);
    if (status) stop("a child fails");
  }
  for (int i = 0; i < 4; i++) pthread_join(threads[i], NULL);
  puts("threads ok");
}
