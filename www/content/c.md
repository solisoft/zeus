# Libraries for C

`zeus build --lib` compiles a file to a shared library that any language with a C interface can load.

```bash
zeus build examples/stats.zs --lib
# examples/libstats.so   the library
# examples/stats.h       its C header
# examples/stats.json    its manifest
```

Only the functions marked `export` are visible. Each gets the name of the file as a prefix.

## The header

```c stats.h
// export def summary(xs: Float[], out: Float[]) -> Bool
int32_t stats_summary(const double *xs, int64_t xs_len, double *out, int64_t out_len, uint8_t *result);
```

| Zeus | As a parameter | As the result |
|---|---|---|
| `Int` | `int64_t` | `int64_t *result` |
| `Float` | `double` | `double *result` |
| `Float32` | `float` | `float *result` |
| `Bool`, `Byte` | `uint8_t` | `uint8_t *result` |
| `String` | `const char *`, and its length in bytes | `char **result, int64_t *result_len` |
| `Int[]`, `Float[]`, `Float32[]`, `Bool[]`, `Byte[]` | an address and a number of elements | not possible |

An array is used in place, without a copy. It is `const` when the compiler has proved that the function only reads it.

To return several values, or an array, let the caller pass an array to fill, as `summary` does with `out`.

## Calling it

A function returns 0 when it succeeded. On 1, `stats_error()` says what went wrong and `result` is not set.

```c
#include <stdio.h>
#include "stats.h"

int main(void) {
  double xs[] = {2, 4, 4, 4, 5, 5, 7, 9}, out[2];
  uint8_t ok;
  if (stats_summary(xs, 8, out, 2, &ok)) {
    fprintf(stderr, "%s\n", stats_error());
    return 1;
  }
  printf("mean %g, deviation %g\n", out[0], out[1]);
}
```

```bash
cc main.c -Iexamples -Lexamples -lstats -Wl,-rpath,'$ORIGIN/examples' -o main
./main        # mean 5, deviation 2
```

With an `out` of one element, the program prints the failure instead of crashing:

```text
index 1 is out of bounds (length 1) at examples/stats.zs:17:7
```

A failure frees everything the call had allocated. The message belongs to the thread and is replaced by its next failure, so two threads can call the library at the same time.

A `String` result was allocated for the caller, who releases it with `stats_free(text)`.

## Traps

- An array passed in cannot grow in place. After a `push`, the function writes to a copy that the caller does not see.
- A recursion that never ends still crashes the process.

## The manifest

`stats.json` describes the library for a program that loads it by name. The library also contains it, returned by `zeus_manifest()`, so the two cannot disagree.

```json stats.json
{"name":"summary","symbol":"stats_summary","params":[{"name":"xs","type":"Float[]","writes":false},{"name":"out","type":"Float[]","writes":true}],"returns":"Bool","effects":[]}
```

`writes` says whether the function may change the array. When the compiler cannot tell, it says `true`.

## One entry point for every function

A program that discovers functions while it runs would need a library such as libffi to call them. `zeus_call` avoids that: it calls the function at a position in the manifest, with its arguments in slots of 16 bytes.

```c
typedef struct {
  union { int64_t i; double f; void *p; } v;
  int64_t len;
} ZSlot;

const char *zeus_manifest(void);
int32_t     zeus_call(int32_t index, const ZSlot *args, ZSlot *result);
const char *zeus_error(void);
void        zeus_free(void *text);
```

A number goes in `i` or `f`. A string or an array puts its address in `p` and its length in `len`. The four names are the same in every library, so load each one with `dlopen(path, RTLD_LOCAL)`.

The manifest's `abi` field is the version of this convention, now 1. Refuse a library that has another.
