// Runs a program and says how long it took, in ms, and the most memory that it
// held, in KB. This is small itself: the count of a program starts from its parent.
#include <stdio.h>
#include <sys/resource.h>
#include <sys/wait.h>
#include <time.h>
#include <unistd.h>

int main(int n, char **args) {
  struct timespec a, b;
  clock_gettime(CLOCK_MONOTONIC, &a);
  pid_t child = fork();
  if (!child) {
    execvp(args[1], args + 1);
    _exit(127);
  }
  int status;
  struct rusage used;
  wait4(child, &status, 0, &used);
  clock_gettime(CLOCK_MONOTONIC, &b);
  double cpu = used.ru_utime.tv_sec * 1e3 + used.ru_utime.tv_usec / 1e3 + used.ru_stime.tv_sec * 1e3 + used.ru_stime.tv_usec / 1e3;
  fprintf(stderr, "%.2f %.2f %ld\n", (b.tv_sec - a.tv_sec) * 1e3 + (b.tv_nsec - a.tv_nsec) / 1e6, cpu, used.ru_maxrss);
  return n < 2 || !WIFEXITED(status) || WEXITSTATUS(status);
}
