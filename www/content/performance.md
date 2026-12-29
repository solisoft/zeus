# Performance

These programs exist in C and in Zeus, in the `bench` folder. The table gives the best of 10 runs, start-up included, with clang 23 at `-O2` for both. The machine has 16 threads and was also doing other work, so differences of a few percent mean nothing.

| Program | C | Zeus | against C | Zeus with `--wrap` | against C |
|---|---:|---:|---:|---:|---:|
| `nbody`, floats in structs | 292 ms | 282 ms | 0.97 | 282 ms | 0.97 |
| `words`, text with one arena per round | 198 ms | 194 ms | 0.98 | 191 ms | 0.96 |
| `sieve`, an array of 50 million | 271 ms | 255 ms | 0.94 | 251 ms | 0.93 |
| `dot`, integers in a vector loop | 122 ms | 143 ms | 1.17 | 125 ms | 1.02 |
| `fib`, integers and recursion | 223 ms | 192 ms | 0.86 | 204 ms | 0.91 |

```bash
cd bench && ./run.sh 10
```

## What the checks cost

Array bounds are always checked, and it barely shows: a simple loop checks them [once before it starts](/docs/internals#how-an-index-is-checked), and the processor predicts the others.

The overflow check shows in `dot`, where it stops the compiler from adding several integers at once. `fib` is nothing but calls and additions, and C with the same check takes 341 ms. Zeus gains that back by copying a small recursive function into itself, which saves most of the calls.

Keep the check while you develop. Use `--wrap` for a kernel where you know the values stay small, or where wrapping is what you want, as in a hash function. `Float` code never pays for it.

## Against Soli

Soli 3.11.4 compiles a typed function over numbers and arrays of numbers to machine code by itself. It does not when the function builds an array, or works on text. The times are in milliseconds, best of 3, and "called from Soli" includes copying the arrays.

| Work | Soli | Zeus, called from Soli |
|---|---:|---:|
| Sieve of 5 million that builds its own array | 1127 | 10 |
| The same loop over an array Soli gives it | 117 | 24 |
| Counting the words of 2.6 MB of text, byte by byte | 236 | 1.3 |
| `fib(38)`, whole programs | 139 | 75 |

```bash
SOLI=path/to/soli bench/soli/run.sh
```

A call costs about 100 ns, plus the copies. So move a whole loop to Zeus and not its body, and keep scratch arrays inside. Expect less from a function that only computes on integers, because Soli compiles it too.

## On several cores

The Mandelbrot set, 1200 by 800, with [`parallel for`](/docs/language#several-cores). The processor has 8 cores, and 16 threads.

| Threads | Time | against `for` |
|---:|---:|---:|
| `for` | 193 ms | 1 |
| 1 | 193 ms | 1 |
| 2 | 97 ms | 2.0 |
| 4 | 49 ms | 3.9 |
| 8 | 25 ms | 7.8 |
| 16 | 16 ms | 11.9 |

```bash
zeus build bench/cores.zs -o cores && ZEUS_THREADS=8 ./cores
```

Loops that only move numbers gain less, because the cores share the memory: five million square roots take 4.7 ms on one core, and 2.5 on 8.

## A language model

A small transformer in Zeus writes [as fast as the same one in C](/docs/model#compared-with-c): 4,685 characters a second against 4,806.

## How long it takes to compile

The best of 15 runs. "Again" is the same build once more, and the last column is the same program in C, with `clang -O2`.

| Program | Lines | `zeus check`, ms | `zeus build`, ms | Again, ms | C, ms |
|---|---:|---:|---:|---:|---:|
| `fib` | 7 | 1.1 | 61 | 1.4 | 60 |
| `sieve` | 19 | 1.2 | 63 | 1.4 | 62 |
| `dot` | 22 | 1.2 | 70 | 1.6 | 66 |
| `words` | 34 | 1.2 | 65 | 1.6 | 67 |
| `nbody` | 87 | 1.3 | 77 | 2.4 | 75 |

Zeus itself takes about a millisecond, to find the types and the lifetimes. The rest is clang and the linker. What they make is kept in `~/.cache/zeus`, so `zeus run` starts a program that did not change at once. The runtime, which is C, is compiled for the first program on a machine, which takes about 250 ms.

```bash
cd bench && ./compile.sh
```

A program of more than about 500 lines is cut into parts, and only the parts that change are compiled again. This is for a library of 10,000 lines and 834 functions, generated for this test, with 16, 4 and 2 threads:

| What changed | 16 threads, ms | 4 threads, ms | 2 threads, ms |
|---|---:|---:|---:|
| All: the first build | 930 | 1,900 | 3,360 |
| One function | 360 | 370 | 380 |
| A new function in the middle | 310 | 310 | 320 |
| A comment at the top | 110 | 120 | 120 |
| Nothing | 54 | 52 | 53 |

With `-g`, every part has the numbers of its lines, so a new line at the top compiles them all again.

## Writing fast code

- Put numbers in structs, and structs in one array. The fields sit side by side in memory.
- Go through a text with `for c in text`, `split`, `lines`, or `bytesize` and `byte`. `length`, `substring` and `index_of` count characters from the start each time.
- Build a long text from a `String[]` and `join`. Each `+` copies the whole text.
- Open an `arena` in a loop that allocates, so the same memory is used again.
- Give an array its size with `Array.new(n, value)` when you know it, instead of pushing.
- Use [blocks](/docs/language#blocks) freely: `map`, `reduce` or your own function with a block run as fast as the loop written by hand. Each `map` or `filter` of a chain makes an array, so one loop is faster than a long chain.
- Sort with `sort` and `sort_by`: a million integers take 19 ms, and a million short texts 95 ms.
- Put `parallel for` on the outer loop, with a function that computes one element. A parallel loop inside another one stays on one core.
- Try `--native` on the machine that will run the program.
