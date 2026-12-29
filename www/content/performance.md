# Performance

These programs exist in C and in Zeus, in the `bench` folder. The table gives the best of 10 runs, start-up included, with clang 23 at `-O2` for both. The machine has 16 threads and was also doing other work, so differences of a few percent mean nothing.

The figures of this table and of the compile times are those of version 0.2, which is [in progress](/docs/changelog). With 0.1 only `fib` differs in this table: 412 ms, 1.8 times the time of C.

| Program | C | Zeus | against C | Zeus with `--wrap` | against C |
|---|---:|---:|---:|---:|---:|
| `nbody`, floats in structs | 289 ms | 279 ms | 0.97 | 278 ms | 0.96 |
| `words`, text with one arena per round | 195 ms | 194 ms | 0.99 | 193 ms | 0.99 |
| `sieve`, an array of 50 million | 266 ms | 285 ms | 1.07 | 285 ms | 1.07 |
| `dot`, integers in a vector loop | 119 ms | 185 ms | 1.55 | 120 ms | 1.01 |
| `fib`, integers and recursion | 219 ms | 196 ms | 0.89 | 201 ms | 0.92 |

```bash
cd bench && ./run.sh 10
```

## What the checks cost

Array bounds are always checked, and it barely shows: the compiler removes most of these checks from loops, and the processor predicts the others.

The overflow check shows in `dot`, where it stops the compiler from adding several integers at once. `fib` is nothing but calls and additions, and C with the same check takes 341 ms. Zeus gains that back by copying a small recursive function into itself, which saves most of the calls.

Keep the check while you develop. Use `--wrap` for a kernel where you know the values stay small, or where wrapping is what you want, as in a hash function. `Float` code never pays for it.

## Against Soli

Soli 3.11.4 compiles a typed function over numbers and arrays of numbers to machine code by itself. It does not when the function builds an array, or works on text. The times are in milliseconds, best of 3, and "called from Soli" includes copying the arrays.

| Work | Soli | Zeus, called from Soli |
|---|---:|---:|
| Sieve of 5 million that builds its own array | 1196 | 14 |
| The same loop over an array Soli gives it | 128 | 31 |
| Counting the words of 2.6 MB of text, byte by byte | 250 | 1.4 |
| `fib(38)`, whole programs | 133 | 77 |

```bash
SOLI=path/to/soli bench/soli/run.sh
```

A call costs about 110 ns, plus the copies. So move a whole loop to Zeus and not its body, keep scratch arrays inside, and do not move a function that only computes on integers: Soli already does as well.

## How long it takes to compile

The best of 15 runs. The last column is the same program in C, with `clang -O2`.

| Program | Lines | `zeus check`, ms | `zeus build`, ms | C, ms |
|---|---:|---:|---:|---:|
| `fib` | 7 | 0.7 | 62 | 58 |
| `sieve` | 19 | 0.9 | 62 | 69 |
| `dot` | 22 | 0.8 | 67 | 68 |
| `words` | 34 | 0.8 | 64 | 70 |
| `nbody` | 87 | 1.0 | 74 | 79 |

Zeus itself takes about a millisecond, to find the types and the lifetimes. The rest is clang and the linker. The runtime, which is C, is compiled once and kept in `~/.cache/zeus`, so the first build on a machine takes about 250 ms.

```bash
cd bench && ./compile.sh
```

A library of 10,000 lines and 834 functions, generated for this test, takes 17 ms to check. Zeus cuts it into parts and compiles them at the same time, so the build depends on the processor: 0.94 s with 16 threads, 1.7 s with 4, 3.3 s with 2.

In version 0.1, `fib` took 135 ms to build and this library 5.8 s.

## Writing fast code

- Put numbers in structs, and structs in one array. The fields sit side by side in memory.
- Walk text with `bytesize`, `byte` and `byteslice`. `length` reads the whole string.
- Open an `arena` in a loop that allocates, so the same memory is used again.
- Give an array its size with `Array.new(n, value)` when you know it, instead of pushing.
- Try `--native` on the machine that will run the program.
