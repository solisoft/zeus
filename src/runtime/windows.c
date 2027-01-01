// What Windows gives to the runtime: the functions of `posix.c`. Texts are
// UTF-8, and the system wants 16 bits for each character.
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>
#include <direct.h>
#include <errno.h>
#include <fcntl.h>
#include <io.h>
#include <sys/stat.h>
#undef near // old words of its headers
#undef far

static uint64_t any_number(void) {
  unsigned a = 0, b = 0;
  LARGE_INTEGER t;
  QueryPerformanceCounter(&t);
  if (rand_s(&a) || rand_s(&b)) return (uint64_t)t.QuadPart ^ (uint64_t)(uintptr_t)&t;
  return (uint64_t)a << 32 | b;
}

static ZRange find_stack(void) {
  ULONG_PTR from, to;
  GetCurrentThreadStackLimits(&from, &to);
  return (ZRange){(char *)from, (char *)to};
}
// The stack of a fiber is that of the thread while it runs.
static ZRange find_memory(const char *p) { (void)p; return find_stack(); }
static void wish_large_pages(char *p, size_t size) { (void)p, (void)size; }
static void keep_memory(void) {}

#ifdef __x86_64__
// The one of clang is in a library that Microsoft's linker does not have.
static int has_avx2(void) {
  static _Atomic int known;
  int n = atomic_load_explicit(&known, memory_order_relaxed);
  if (!n) {
    n = IsProcessorFeaturePresent(40 /* PF_AVX2_INSTRUCTIONS_AVAILABLE */) ? 1 : 2;
    atomic_store_explicit(&known, n, memory_order_relaxed);
  }
  return n == 1;
}
#endif

#ifdef __x86_64__
// Back to a `try`. The `longjmp` of Windows goes through each function on the
// way to look for something to do there, which those of Zeus do not describe.
// The one of clang loses the registers from xmm6 on. So these keep what a
// function has to give back as it was, and where it was called from.
#define EACH_KEPT(DO)                                                                                                  \
  DO("%rbx", 16) DO("%rbp", 24) DO("%rsi", 32) DO("%rdi", 40) DO("%r12", 48) DO("%r13", 56) DO("%r14", 64) DO("%r15", 72)
#define EACH_KEPT_FLOAT(DO)                                                                                            \
  DO("%xmm6", 80) DO("%xmm7", 96) DO("%xmm8", 112) DO("%xmm9", 128) DO("%xmm10", 144) DO("%xmm11", 160)                \
  DO("%xmm12", 176) DO("%xmm13", 192) DO("%xmm14", 208) DO("%xmm15", 224)
#define KEEP(R, AT) "movq " R ", " #AT "(%rcx)\n"
#define KEEP_FLOAT(R, AT) "movups " R ", " #AT "(%rcx)\n"
#define TAKE(R, AT) "movq " #AT "(%rcx), " R "\n"
#define TAKE_FLOAT(R, AT) "movups " #AT "(%rcx), " R "\n"
__attribute__((naked)) int zs_set(ZJump to) {
  __asm__("movq (%rsp), %rax\n"
          "leaq 8(%rsp), %rdx\n"
          "movq %rax, (%rcx)\n"
          "movq %rdx, 8(%rcx)\n" EACH_KEPT(KEEP) EACH_KEPT_FLOAT(KEEP_FLOAT) "xorl %eax, %eax\n"
          "retq");
}
__attribute__((naked)) void zs_jump(ZJump to) {
  __asm__(EACH_KEPT(TAKE) EACH_KEPT_FLOAT(TAKE_FLOAT) "movq 8(%rcx), %rsp\n"
          "movl $1, %eax\n"
          "jmpq *(%rcx)");
}
#endif

// ---- threads ---------------------------------------------------------------

typedef SRWLOCK ZLock;
typedef CONDITION_VARIABLE ZBell;
typedef HANDLE ZThread;
#define LOCK_READY SRWLOCK_INIT
#define BELL_READY CONDITION_VARIABLE_INIT

static void new_lock(ZLock *l) { InitializeSRWLock(l); }
static void end_lock(ZLock *l) { (void)l; }
static void lock(ZLock *l) { AcquireSRWLockExclusive(l); }
static void unlock(ZLock *l) { ReleaseSRWLockExclusive(l); }
static void new_bell(ZBell *b) { InitializeConditionVariable(b); }
static void end_bell(ZBell *b) { (void)b; }
static void wait_bell(ZBell *b, ZLock *l) { SleepConditionVariableSRW(b, l, INFINITE, 0); }
static void ring(ZBell *b) { WakeConditionVariable(b); }
static void ring_all(ZBell *b) { WakeAllConditionVariable(b); }

enum { STACK = 8 << 20 };
typedef struct { void *(*work)(void *); void *with; } ZTask;
static DWORD WINAPI run_task(void *task) {
  ZTask t = *(ZTask *)task;
  free(task);
  t.work(t.with);
  return 0;
}
static int start_threads(ZThread *to, int count, void *(*work)(void *), void *with) {
  int n = 0;
  for (; n < count; n++) {
    ZTask *task = malloc(sizeof *task);
    if (!task) break;
    *task = (ZTask){work, with};
    to[n] = CreateThread(NULL, STACK, run_task, task, STACK_SIZE_PARAM_IS_A_RESERVATION, NULL);
    if (!to[n]) {
      free(task);
      break;
    }
  }
  return n;
}
static void end_thread(ZThread t) {
  WaitForSingleObject(t, INFINITE);
  CloseHandle(t);
}
static void nap(void) { Sleep(1); }

static void *open_vulkan(void) { return LoadLibraryExW(L"vulkan-1.dll", NULL, LOAD_LIBRARY_SEARCH_SYSTEM32); }
static void *find_function(void *library, const char *name) { return (void *)GetProcAddress(library, name); }

// The threads of a loop stay for the next one in a program, and end with it. In
// a library each loop has its own: Windows holds a lock while it unloads one,
// and a thread that ends wants it too, so waiting for it there would never end.
#ifdef ZS_LIB
enum { KEEPS_THREADS = 0 };
#else
enum { KEEPS_THREADS = 1 };
#endif

static int count_cores(void) {
  DWORD_PTR mine = 0, all = 0;
  if (GetProcessAffinityMask(GetCurrentProcess(), &mine, &all) && mine) return __builtin_popcountll(mine);
  SYSTEM_INFO about;
  GetSystemInfo(&about);
  return (int)about.dwNumberOfProcessors;
}
static int64_t nanoseconds(void) {
  LARGE_INTEGER t, second;
  QueryPerformanceCounter(&t);
  QueryPerformanceFrequency(&second);
  return t.QuadPart / second.QuadPart * 1000000000 + t.QuadPart % second.QuadPart * 1000000000 / second.QuadPart;
}
double zs_clock(void) {
  FILETIME t;
  GetSystemTimePreciseAsFileTime(&t);
  // In 100 ns since 1601.
  int64_t n = (int64_t)((uint64_t)t.dwHighDateTime << 32 | t.dwLowDateTime) - 116444736000000000;
  return (double)(n / 10000000) + (double)(n % 10000000) / 1e7;
}

// ---- texts -----------------------------------------------------------------

typedef struct { wchar_t text[4096]; } ZWide;
// Nothing has the empty name, and what does not fit gets it.
static const wchar_t *utf16(ZWide *to, const char *s) {
  if (!MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, to->text, sizeof to->text / sizeof *to->text)) to->text[0] = 0;
  return to->text;
}
// `n` units, or up to the first 0 if it is -1. To `free`.
static char *narrow(const wchar_t *s, int n, int *len) {
  if (n < 0) n = (int)wcslen(s);
  int size = n ? WideCharToMultiByte(CP_UTF8, 0, s, n, NULL, 0, NULL, NULL) : 0;
  char *to = malloc((size_t)size + 1);
  if (!to) return NULL;
  if (n) WideCharToMultiByte(CP_UTF8, 0, s, n, to, size, NULL, NULL);
  to[size] = 0;
  if (len) *len = size;
  return to;
}

// ---- files -----------------------------------------------------------------

typedef struct { int64_t st_size; int st_mode; uint64_t disk, number; } ZAbout;
#ifndef S_ISREG
#define S_ISREG(mode) (((mode) & _S_IFMT) == _S_IFREG)
#endif
#ifndef S_ISDIR
#define S_ISDIR(mode) (((mode) & _S_IFMT) == _S_IFDIR)
#endif

static int failed(void) {
  switch (GetLastError()) {
    case ERROR_FILE_NOT_FOUND: case ERROR_PATH_NOT_FOUND: case ERROR_INVALID_NAME: case ERROR_BAD_PATHNAME:
      errno = ENOENT; break;
    case ERROR_ACCESS_DENIED: case ERROR_SHARING_VIOLATION: case ERROR_LOCK_VIOLATION: errno = EACCES; break;
    case ERROR_ALREADY_EXISTS: case ERROR_FILE_EXISTS: errno = EEXIST; break;
    case ERROR_DISK_FULL: errno = ENOSPC; break;
    case ERROR_NOT_ENOUGH_MEMORY: errno = ENOMEM; break;
    default: errno = EIO;
  }
  return -1;
}
static int about_handle(HANDLE h, ZAbout *about) {
  BY_HANDLE_FILE_INFORMATION i;
  *about = (ZAbout){0};
  // The console, a pipe or `NUL`.
  if (GetFileType(h) != FILE_TYPE_DISK) return 0;
  if (!GetFileInformationByHandle(h, &i)) return failed();
  about->st_size = (int64_t)((uint64_t)i.nFileSizeHigh << 32 | i.nFileSizeLow);
  about->st_mode = i.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY ? _S_IFDIR : _S_IFREG;
  about->disk = i.dwVolumeSerialNumber;
  about->number = (uint64_t)i.nFileIndexHigh << 32 | i.nFileIndexLow;
  return 0;
}
static int seek_file(int fd, int64_t to) { return _lseeki64(fd, to, SEEK_SET) < 0; }
static int about_open(int fd, ZAbout *about) { return about_handle((HANDLE)_get_osfhandle(fd), about); }
static int about_path(const char *path, ZAbout *about) {
  ZWide name;
  // No right is asked, so a file that another program has open answers too.
  HANDLE h = CreateFileW(utf16(&name, path), 0, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, NULL, OPEN_EXISTING,
                         FILE_FLAG_BACKUP_SEMANTICS, NULL);
  if (h == INVALID_HANDLE_VALUE) return failed();
  int end = about_handle(h, about);
  CloseHandle(h);
  return end;
}
static int same_file(const ZAbout *a, const ZAbout *b) { return a->disk == b->disk && a->number == b->number; }
// Windows refuses the right to a folder where the others say what it is.
static int or_folder(const char *path, int end) {
  ZAbout about;
  if (end < 0 && errno == EACCES && !about_path(path, &about) && S_ISDIR(about.st_mode)) errno = EISDIR;
  return end;
}

#define O_RDONLY _O_RDONLY
#define O_WRONLY _O_WRONLY
#define O_CREAT _O_CREAT
#define O_TRUNC _O_TRUNC
#define O_APPEND _O_APPEND
static int open_file(const char *path, int how, int mode) {
  ZWide name;
  (void)mode;
  // These names mean the same everywhere.
  if (!strcmp(path, "/dev/stdout")) return _dup(1);
  if (!strcmp(path, "/dev/stderr")) return _dup(2);
  if (!strcmp(path, "/dev/null")) path = "NUL";
  return or_folder(path, _wopen(utf16(&name, path), how | _O_BINARY | _O_NOINHERIT, _S_IREAD | _S_IWRITE));
}
static int64_t read_part(int fd, char *to, size_t size) { return _read(fd, to, (unsigned)size); }
static int64_t write_part(int fd, const char *from, size_t size) { return _write(fd, from, (unsigned)size); }
static int close_file(int fd) { return _close(fd); }
static int delete_file(const char *path) {
  ZWide name;
  return or_folder(path, _wunlink(utf16(&name, path)));
}
static int move_file(const char *path, const char *to) {
  ZWide name, other;
  return MoveFileExW(utf16(&name, path), utf16(&other, to), MOVEFILE_REPLACE_EXISTING | MOVEFILE_COPY_ALLOWED) ? 0 : failed();
}
static int make_folder(const char *path) {
  ZWide name;
  size_t n = strlen(path);
  if (n && path[n - 1] == ':') return 0; // `C:`
  return _wmkdir(utf16(&name, path));
}

enum { FOLDS_NAMES = 1, TWO_SLASHES = 1 };

typedef struct { HANDLE all; WIN32_FIND_DATAW one; int first; char name[1024]; } ZFolder;
// The path ends with a slash, or is empty.
static int open_folder(ZFolder *f, const char *path) {
  ZWide name;
  char all[4100];
  snprintf(all, sizeof all, "%s*", path);
  f->first = 1;
  return (f->all = FindFirstFileW(utf16(&name, all), &f->one)) != INVALID_HANDLE_VALUE;
}
static const char *next_name(ZFolder *f, int *folder) {
  if (!f->first && !FindNextFileW(f->all, &f->one)) return NULL;
  f->first = 0;
  *folder = (f->one.dwFileAttributes & FILE_ATTRIBUTE_DIRECTORY) != 0;
  if (!WideCharToMultiByte(CP_UTF8, 0, f->one.cFileName, -1, f->name, sizeof f->name, NULL, NULL)) f->name[0] = 0;
  return f->name;
}
static void close_folder(ZFolder *f) { FindClose(f->all); }

// ---- input, environment and start ------------------------------------------

static int64_t read_line(char **text) {
  HANDLE in = GetStdHandle(STD_INPUT_HANDLE);
  DWORD mode;
  *text = NULL;
  if (GetConsoleMode(in, &mode)) {
    // A console gives its letters as it has them.
    static wchar_t line[8192];
    DWORD n = 0;
    int len = 0;
    if (!ReadConsoleW(in, line, sizeof line / sizeof *line, &n, NULL) || !n || line[0] == 26) return -1; // Ctrl-Z
    *text = narrow(line, (int)n, &len);
    return *text ? len : -1;
  }
  size_t room = 0, n = 0;
  for (int c; (c = fgetc(stdin)) != EOF;) {
    if (n + 1 >= room) {
      char *more = realloc(*text, room = room ? room * 2 : 128);
      if (!more) return -1;
      *text = more;
    }
    (*text)[n++] = (char)c;
    if (c == '\n') break;
  }
  return n ? (int64_t)n : -1;
}
static char *variable(const char *name) {
  ZWide of;
  DWORD n = GetEnvironmentVariableW(utf16(&of, name), NULL, 0);
  wchar_t *v = n ? malloc(n * sizeof *v) : NULL;
  if (!v) return NULL;
  n = GetEnvironmentVariableW(of.text, v, n);
  char *text = narrow(v, (int)n, NULL);
  free(v);
  return text;
}

// Runs a program to its end, and gives its exit code, or -1 when it cannot start.
// It has the input and the outputs of this one. Windows takes one line for all
// the words: each goes between quotes, where backslashes count before a quote.
static int run_program(char **words, int count) {
  size_t size = 1;
  for (int i = 0; i < count; i++) size += 2 * strlen(words[i]) + 3;
  wchar_t *line = malloc(size * sizeof *line), *to = line;
  if (!line) return errno = ENOMEM, -1;
  for (int i = 0; i < count; i++) {
    int room = (int)strlen(words[i]) + 1;
    wchar_t *word = malloc((size_t)room * sizeof *word);
    if (!word || !MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, words[i], -1, word, room)) {
      free(word), free(line);
      return errno = EINVAL, -1;
    }
    if (i) *to++ = ' ';
    *to++ = '"';
    size_t slashes = 0;
    for (const wchar_t *c = word; *c; c++) {
      if (*c == '"')
        for (slashes++; slashes; slashes--) *to++ = '\\';
      slashes = *c == '\\' ? slashes + 1 : 0;
      *to++ = *c;
    }
    for (; slashes; slashes--) *to++ = '\\';
    *to++ = '"';
    free(word);
  }
  *to = 0;
  STARTUPINFOW how = {.cb = sizeof how, .dwFlags = STARTF_USESTDHANDLES};
  how.hStdInput = GetStdHandle(STD_INPUT_HANDLE);
  how.hStdOutput = GetStdHandle(STD_OUTPUT_HANDLE);
  how.hStdError = GetStdHandle(STD_ERROR_HANDLE);
  PROCESS_INFORMATION it;
  BOOL runs = CreateProcessW(NULL, line, NULL, NULL, TRUE, 0, NULL, NULL, &how, &it);
  if (!runs) failed();
  free(line);
  if (!runs) return -1;
  DWORD end = 1;
  WaitForSingleObject(it.hProcess, INFINITE);
  GetExitCodeProcess(it.hProcess, &end);
  CloseHandle(it.hThread), CloseHandle(it.hProcess);
  // What the system stops has a large number, which is not -1 here.
  return (int)(end & 0x7fffffff);
}

#ifndef ZS_LIB
static int program(int count, char **arguments);

// The arguments, from one line for all: a quote starts or ends a part with
// spaces, and backslashes only count before a quote.
static int split_line(const wchar_t *s, char ***to) {
  size_t size = wcslen(s) + 1;
  wchar_t *one = malloc(size * sizeof *one);
  char **all = malloc((size / 2 + 2) * sizeof *all);
  int count = 0;
  if (!one || !all) return 0;
  for (;;) {
    while (*s == ' ' || *s == '\t') s++;
    if (!*s) break;
    size_t n = 0;
    for (int in = 0; *s && (in || (*s != ' ' && *s != '\t'));) {
      size_t slashes = 0;
      // The name of the program has no such rule.
      while (count && s[slashes] == '\\') slashes++;
      int quote = s[slashes] == '"';
      for (size_t i = 0; i < (quote ? slashes / 2 : slashes); i++) one[n++] = '\\';
      s += slashes;
      if (quote && slashes % 2) one[n++] = *s++;
      else if (quote && in && count && s[1] == '"') one[n++] = '"', s += 2;
      else if (quote) in = !in, s++;
      else if (*s && (in || (*s != ' ' && *s != '\t'))) one[n++] = *s++;
    }
    all[count++] = narrow(one, (int)n, NULL);
  }
  free(one);
  *to = all;
  return count;
}
static UINT old_page;
static void restore_page(void) { SetConsoleOutputCP(old_page); }

static DWORD WINAPI start(void *unused) {
  (void)unused;
  char **arguments;
  int count = split_line(GetCommandLineW(), &arguments);
  return (DWORD)program(count, arguments);
}
int main(void) {
  DWORD mode, end = 1;
  _setmode(0, _O_BINARY), _setmode(1, _O_BINARY), _setmode(2, _O_BINARY);
  if (GetConsoleMode(GetStdHandle(STD_OUTPUT_HANDLE), &mode) || GetConsoleMode(GetStdHandle(STD_ERROR_HANDLE), &mode)) {
    old_page = GetConsoleOutputCP();
    if (old_page != CP_UTF8 && SetConsoleOutputCP(CP_UTF8)) atexit(restore_page);
  }
  // The first thread has a stack of 1 MB, and the others what they ask for.
  HANDLE t = CreateThread(NULL, STACK, start, NULL, STACK_SIZE_PARAM_IS_A_RESERVATION, NULL);
  if (!t) return (int)start(NULL);
  WaitForSingleObject(t, INFINITE);
  GetExitCodeThread(t, &end);
  return (int)end;
}
#endif
