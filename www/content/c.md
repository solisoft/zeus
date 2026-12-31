# Calling Zeus from C

`zeus build --lib` compiles a file to a shared library that any language with a C interface can load.

Run the example from the repository root on Linux. The linker command below uses the Linux `$ORIGIN` convention. On macOS, use `-Wl,-rpath,@loader_path/examples` instead. See [Windows linking](/docs/getting-started#on-windows) for DLLs.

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
| `Int8`, `Int16`, `Int32` | `int8_t`, `int16_t`, `int32_t` | `int8_t *result`… |
| `String` | `const char *`, and its length in bytes | `char **result, int64_t *result_len` |
| `Float[]`, and the other arrays of numbers and `Bool` | `double *`, and its number of elements | `double **result, int64_t *result_len` |

An array is used in place, without a copy. It is `const` when the compiler has proved that the function only reads it.

To return several values, return an array, or let the caller pass one to fill, as `summary` does with `out`. Filling saves the copy that a returned array costs.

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

A `String` or an array that comes back was allocated for the caller, who releases it with `stats_free(result)`.

## Traps

- An array passed in cannot grow in place. After a `push`, the function writes to a copy that the caller does not see.

## The manifest

`stats.json` describes the library for a program that loads it by name. The library also contains it, returned by `zeus_manifest()`, so the two cannot disagree.

```json stats.json
{"name":"summary","symbol":"stats_summary","params":[{"name":"xs","type":"Float[]","writes":false},{"name":"out","type":"Float[]","writes":true}],"returns":"Bool","effects":[]}
```

`writes` says whether the function may change the array. When the compiler cannot tell, it says `true`.

`effects` lists what else a call does: `prints`, `allocates`, `calls C`, `reads the system`, `changes the system`, and `keeps` when it uses what the library [keeps from one call to the next](/docs/memory#what-a-library-keeps). Such calls take turns, so any thread can make them.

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
void        zeus_free(void *result);
```

A number goes in `i` or `f`. A string or an array puts its address in `p` and its length in `len`, for an argument as for a result. The four names are the same in every library, so load each one with `dlopen(path, RTLD_LOCAL)`.

The manifest's `abi` field is the version of this convention: 1, or 2 for a library with a function that returns an array. Refuse a library that has another.

## Calling C

`extern def` names a C function of the standard library. Numbers and `Bool` can cross.

```zeus run
extern def cos(x: Float) -> Float

print(cos(0.0))
```

```output
1
```
