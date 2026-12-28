# Performance

These programs exist in C and in Zeus, in the `bench` folder. The table gives the best of 5 runs, start-up included, with clang 23 at `-O2` for both. The machine has 16 threads and was also doing other work.

| Program | C | Zeus | against C | Zeus with `--wrap` | against C |
|---|---:|---:|---:|---:|---:|
| `nbody`, floats in structs | 292 ms | 282 ms | 0.97 | 287 ms | 0.98 |
| `words`, text with one arena per round | 201 ms | 191 ms | 0.95 | 187 ms | 0.93 |
| `sieve`, an array of 50 million | 273 ms | 290 ms | 1.06 | 304 ms | 1.11 |
| `dot`, integers in a vector loop | 120 ms | 185 ms | 1.54 | 123 ms | 1.02 |
| `fib`, integers and recursion | 222 ms | 415 ms | 1.87 | 227 ms | 1.02 |

```bash
cd bench && ./run.sh 5
```

## What the checks cost

Array bounds are always checked, and it barely shows: the compiler removes most of these checks from loops, and the processor predicts the others.

The overflow check is what separates the last two rows. In `dot` it stops the compiler from adding several integers at once. In `fib` there is almost nothing else to do; C with the same check takes 341 ms. Another 70 ms are not explained yet.

Keep the check while you develop. Use `--wrap` for a kernel where you know the values stay small, or where wrapping is what you want, as in a hash function. `Float` code never pays for it.

## Against Soli

Soli 3.11.4 compiles a typed function over numbers and arrays of numbers to machine code by itself. It does not when the function builds an array, or works on text. The times are in milliseconds, best of 3, and "called from Soli" includes copying the arrays.

| Work | Soli | Zeus, called from Soli |
|---|---:|---:|
| Sieve of 5 million that builds its own array | 1196 | 14 |
| The same loop over an array Soli gives it | 128 | 31 |
| Counting the words of 2.6 MB of text, byte by byte | 250 | 1.4 |
| `fib(38)`, whole programs | 133 | 158 |

```bash
SOLI=path/to/soli bench/soli/run.sh
```

A call costs about 110 ns, plus the copies. So move a whole loop to Zeus and not its body, keep scratch arrays inside, and do not move a function that only computes on integers: Soli already does as well.

## Writing fast code

- Put numbers in structs, and structs in one array. The fields sit side by side in memory.
- Walk text with `bytesize`, `byte` and `byteslice`. `length` reads the whole string.
- Open an `arena` in a loop that allocates, so the same memory is used again.
- Give an array its size with `Array.new(n, value)` when you know it, instead of pushing.
- Try `--native` on the machine that will run the program.
