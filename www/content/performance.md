# Performance

Compare [Zeus, C, Rust and Blood](/docs/benchmarks) on four native programs, with the individual timings and instructions to repeat the measurements.

Choose the measurement closest to your application. Compare [native loops](/docs/benchmarks), [HTTP requests](/docs/benchmarks#http-api), [Ruby calls](#calling-from-ruby) or [multicore scaling](#on-several-cores). A speedup for a native loop excludes the cost of moving data across a language boundary.

These programs exist in C and in Zeus, in the `bench` folder. The table gives the best of 10 runs, start-up included, with clang 23 at `-O2` for both. The machine has 16 threads and was also doing other work, so differences of a few percent mean nothing.

| Program | C | Zeus | against C | Zeus with `--wrap` | against C |
|---|---:|---:|---:|---:|---:|
| `nbody`, floats in structs | 292 ms | 280 ms | 0.96 | 281 ms | 0.96 |
| `words`, text with one arena per round | 201 ms | 194 ms | 0.97 | 190 ms | 0.95 |
| `sieve`, an array of 50 million | 264 ms | 243 ms | 0.92 | 242 ms | 0.92 |
| `dot`, integers in a vector loop | 123 ms | 142 ms | 1.15 | 124 ms | 1.01 |
| `fib`, integers and recursion | 221 ms | 199 ms | 0.90 | 203 ms | 0.92 |

```bash
cd bench && ./run.sh 10
```

### Twenty-one kernels

Shorter programs, each with one loop that does the work: text, tables, matrices, trees, hashing. They are in `bench/kernels`, written the same way in both languages.

| Kernel | C | Zeus | against C | with `--wrap`, against C |
|---|---:|---:|---:|---:|
| `life`, the game of life, bytes in a table | 57.9 ms | 20.3 ms | 0.35 | 0.35 |
| `hashstr`, counting words in a hash | 35.3 ms | 19.3 ms | 0.55 | 0.54 |
| `mandel`, the Mandelbrot set | 53.7 ms | 37.2 ms | 0.69 | 0.64 |
| `matmul`, a product of two matrices | 9.6 ms | 8.4 ms | 0.87 | 0.88 |
| `heap`, a queue with priorities | 53.8 ms | 50.3 ms | 0.94 | 0.99 |
| `knapsack`, the best total of a bag | 7.3 ms | 6.9 ms | 0.94 | 1.01 |
| `hashint`, a hash of whole numbers | 115.6 ms | 110.5 ms | 0.96 | 0.94 |
| `floyd`, the shortest paths | 9.2 ms | 9.0 ms | 0.98 | 0.94 |
| `spectral`, the norm of a matrix | 9.4 ms | 9.2 ms | 0.98 | 0.98 |
| `tree`, a binary tree in an array | 38.9 ms | 38.3 ms | 0.98 | 1.02 |
| `crc`, a checksum with a table | 37.4 ms | 37.7 ms | 1.01 | 1.01 |
| `fannkuch`, permutations | 8.5 ms | 8.7 ms | 1.03 | 1.03 |
| `queens`, eleven queens, with bits | 0.7 ms | 0.7 ms | 1.03 | 1.03 |
| `quicksort`, a sort in place | 50.3 ms | 52.2 ms | 1.04 | 1.04 |
| `lu`, a matrix in two triangles | 3.6 ms | 3.7 ms | 1.05 | 1.06 |
| `sha256`, the hash of a text | 17.6 ms | 18.6 ms | 1.06 | 1.08 |
| `edit`, the distance between two texts | 6.3 ms | 6.7 ms | 1.07 | 0.97 |
| `histogram`, counting bytes | 10.5 ms | 11.6 ms | 1.11 | 1.01 |
| `parseint`, writing and reading numbers | 20.6 ms | 24.1 ms | 1.17 | 1.08 |
| `base64`, bytes into letters | 7.6 ms | 9.6 ms | 1.26 | 1.22 |
| `collatz`, the longest chain of numbers | 40.1 ms | 52.6 ms | 1.31 | 1.00 |
| Mean | | | 0.94 | 0.92 |
| Median | | | 1.01 | 1.01 |

The mean owes much to `life`, `hashstr` and `mandel`: the median says more. The slowest are:

- `collatz`, which does nothing but one product and two additions at each turn, and checks them. The same loop in C takes 48 ms with these checks, and Zeus 40 without them.
- `base64`, where C knows the size of the data when it compiles. It is written in the program, and clang makes a better loop of the last sum with it: 2.5 ms, but 3.8 when the size comes from elsewhere, as in Zeus.
- `parseint`, which checks the numbers that it reads, for 1.9 ms, and that its text is good UTF-8, for 0.6.

```bash
python3 bench/kernels/run.py
```

## What the checks cost

Array bounds are always checked, and it barely shows: a simple loop checks them [once before it starts](/docs/internals#how-an-index-is-checked), and the processor predicts the others.

The table has the `dot` of version 1.3.0. Version 1.4.0 checks [small numbers together](/docs/internals#what-else-a-loop-checks-once), so it can add several products at once, and is faster than C [on this program](/docs/benchmarks). `fib` is nothing but calls and additions, and C with the same check takes 339 ms. Zeus gains that back by copying a small recursive function into itself, which saves most of the calls.

Keep the check while you develop. Use `--wrap` for a kernel where you know the values stay small, or where wrapping is what you want, as in a hash function. `Float` code never pays for it.

## Against Soli

Soli 3.11.6 compiles a typed function over numbers and arrays of numbers to machine code by itself. It does not when the function builds an array, or works on text. The times are in milliseconds, best of 3, and "called from Soli" includes copying the arrays.

| Work | Soli | Zeus, called from Soli |
|---|---:|---:|
| Sieve of 5 million that builds its own array | 1,205 | 9 |
| The same loop over an array Soli gives it | 132 | 20 |
| Counting the words of 2.6 MB of text, byte by byte | 256 | 1.4 |
| `fib(38)`, whole programs | 142 | 75 |

```bash
SOLI=path/to/soli bench/soli/run.sh
```

A call costs about 50 ns with the Soli that comes after 3.13.0, and 85 before, plus [the copies](/docs/soli#arrays-are-copied). So move a whole loop to Zeus and not its body, and keep scratch arrays inside. Expect less from a function that only computes on integers, because Soli compiles it too.

## Calling from Ruby

The [Ruby example](/docs/ruby#counting-bytes) counts occurrences of all 256 byte values. With YJIT, one call to Zeus takes about 1/13 of the time of the Ruby loop at 1 KiB, and 1/104 at 8 MiB.

| Input | Ruby | Ruby calling Zeus | Ruby with YJIT | Ruby with YJIT calling Zeus |
| --- | ---: | ---: | ---: | ---: |
| 1 KiB | 0.037 ms | 0.002 ms | 0.026 ms | 0.002 ms |
| 1 MiB | 40.006 ms | 0.274 ms | 26.314 ms | 0.265 ms |
| 8 MiB | 307.143 ms | 2.062 ms | 213.836 ms | 2.053 ms |

These are medians of ten runs after two warm-ups per implementation on an AMD Ryzen 7 255 running x86-64 Linux, with Ruby 4.0.10, the binding that comes after Zeus 1.4.1 with its extension, and Clang 23.1.8. Through Fiddle, 1 KiB takes 0.021 ms and 8 MiB 2.9. The [script](https://github.com/solisoft/zeus/blob/main/bench/histogram.rb) alternates which implementation runs first. It times the creation of the 256 counters and the entire call. It loads the library and builds the input outside the timed section and checks every counter after each run. For a call with little or no work, see [what a call costs](/docs/ruby#what-a-call-costs).

From the repository root, with the [gem](/docs/ruby#install-the-gem-locally) installed, run the following commands. The last one needs a Ruby build with YJIT.

```bash
zeus build examples/stats.zs --lib -o libstats.so
ruby --disable-yjit bench/histogram.rb ./libstats.so
ruby --yjit bench/histogram.rb ./libstats.so
```

## On several cores

The Mandelbrot set, 1200 by 800, with [`parallel for`](/docs/cores). The processor has 8 cores, and 16 threads.

| Threads | Time | against `for` |
|---:|---:|---:|
| `for` | 193 ms | 1 |
| 1 | 193 ms | 1 |
| 2 | 97 ms | 2.0 |
| 4 | 50 ms | 3.9 |
| 8 | 25 ms | 7.7 |
| 16 | 16 ms | 12.4 |

```bash
zeus build bench/cores.zs -o cores && ZEUS_THREADS=8 ./cores
```

Loops that only move numbers gain less, because the cores share the memory: to double five million numbers takes 3.2 ms on one core and 2.2 on 8, when their square roots take 9.8 and 2.4.

## On the graphics card

The same program with [`gpu for`](/docs/graphics-card), on the 16 threads, on the card, then on the card in a browser. It is the small one inside this processor, a Radeon 780M. The arrays are there already, and stay there.

| Loop | 16 threads | Card | Card, in a browser |
|---|---:|---:|---:|
| The Mandelbrot set, 1920 by 1080 | 28 ms | 0.9 ms | 1.3 ms |
| The product of two matrices, 1024 by 1024 | 13 ms | 1.5 ms | 2.4 ms |
| [The temple](/docs/demos#a-temple-in-the-sun), 840 by 520 | 50 ms | 5.6 ms | 8 ms |

```bash
zeus build bench/card.zs -o card && ZEUS_CARD=off ./card && ./card
zeus build bench/temple.zs -o temple && ZEUS_CARD=off ./temple && ./temple
zeus build bench/card.zs --wasm -o card.js && node tests/wasm/card.mjs card.js && cat card.js.out
```

The order of the loops counts more on the cores than on the card. They need 13 ms for the product when it adds whole rows, and 390 when it computes the elements one by one, as the card likes it. The program has both.

What costs is the way there and back, and more so in a browser. There, a loop that does nothing takes 0.2 ms, and the product 8.4 ms when its three arrays of 4 MB travel each time. A program needs 0.05 ms and 2.4. A card with its own memory computes faster than this one, and its arrays have a longer way to go.

## A language model

A small transformer in Zeus writes [as fast as the same one in C](/docs/train#compared-with-c): 4,685 characters a second against 4,806.

[A real one](/docs/model#a-model-that-answers), Qwen3 0.6B in 8 bits, against Ollama 0.40.19 with the same file, on the same card:

| | Zeus, 8 cores | Zeus, card | Ollama, card |
|---|---:|---:|---:|
| Writes, pieces a second | 60 | 95 | 99 |
| Reads a text of about 600 pieces, pieces a second | 135 | 3,638 | 2,798 |
| Opens the model | 0.4 s | 0.6 s | 0.6 s |

Zeus reads faster, and Ollama writes a little faster. To write a piece, the card reads all the 634 MB of the model, and its memory sets the pace: these reads take 8.6 of the 10.5 ms in Zeus. To read a text, it takes up to 256 pieces at a time and computes more than it reads. For texts of other sizes, in pieces a second:

| Pieces | Zeus | Ollama | Zeus, one text after the other | Ollama, the same |
|---:|---:|---:|---:|---:|
| 27 | 1,106 | 854 | 1,365 | 879 |
| 52 | 1,517 | 1,327 | 2,070 | 1,685 |
| 136 | 2,379 | 1,653 | 3,961 | 2,551 |
| 611 | 3,638 | 2,798 | 5,216 | 3,624 |
| 1,419 | 3,850 | 2,992 | 4,408 | 3,322 |
| 3,502 | 2,943 | 2,654 | 3,084 | 2,660 |

In the first two columns the card rests 1.2 s before each text, as between two questions, and it needs 0.15 s to reach its full speed again. These are the medians of 5 turns, and of 7 in the last two columns, where the two programs take the same texts one after the other. A question of 17 pieces takes 24 ms, and 28 with Ollama. The two do not always write the same first piece: when two are almost as likely, the last digits decide.

```bash
zeus build examples/qwen/write.zs --native -o write
./write Qwen3-0.6B-Q8_0.gguf "Tell a long story about a fox who learns to sail." 300
ZEUS_CARD=off ZEUS_THREADS=8 ./write Qwen3-0.6B-Q8_0.gguf "Tell a long story about a fox who learns to sail." 300
```

## How long it takes to compile

The best of 15 runs. "Again" is the same build once more, and the last column is the same program in C, with `clang -O2`.

| Program | Lines | `zeus check`, ms | `zeus build`, ms | Again, ms | C, ms |
|---|---:|---:|---:|---:|---:|
| `fib` | 7 | 1.2 | 63 | 1.6 | 59 |
| `sieve` | 19 | 1.1 | 63 | 1.7 | 65 |
| `dot` | 22 | 1.3 | 73 | 1.5 | 66 |
| `words` | 34 | 1.2 | 69 | 1.8 | 70 |
| `nbody` | 87 | 1.4 | 82 | 2.2 | 81 |

Zeus itself takes about a millisecond, to find the types and the lifetimes. The rest is clang and the linker. What they make is kept in `~/.cache/zeus`, so `zeus run` starts a program that did not change at once. The runtime, which is C, is compiled for the first program on a machine, which takes nearly a second.

```bash
cd bench && ./compile.sh
```

A program of more than about 500 lines is cut into parts, and only the parts that change are compiled again. This is for a library of 10,000 lines and 400 functions, written for this test, on the 8 cores and on fewer:

| What changed | 8 cores, ms | 4 cores, ms | 2 cores, ms |
|---|---:|---:|---:|
| All: the first build | 659 | 1,269 | 2,357 |
| One function | 190 | 198 | 192 |
| A new function in the middle | 196 | 196 | 198 |
| A comment at the top | 66 | 66 | 72 |
| Nothing | 66 | 66 | 63 |

```bash
python3 bench/library.py
```

With `-g`, every part has the numbers of its lines, so a new line at the top compiles them all again.

## Writing fast code

- Put numbers in structs, and structs in one array. The fields sit side by side in memory.
- Go through a text with `for c in text`, `split`, `lines`, or `bytesize` and `byte`. `length`, `substring` and `index_of` count characters from the start each time.
- Build a long text from a `String[]` and `join`. Each `+` copies the whole text.
- Open an `arena` in a loop that allocates, so the same memory is used again.
- Give an array its size with `Array.new(n, value)` when you know it, instead of pushing.
- Use [blocks](/docs/arrays#blocks) freely: `map`, `reduce` or your own function with a block run as fast as the loop written by hand. Each `map` or `filter` of a chain makes an array, so one loop is faster than a long chain.
- Sort with `sort` and `sort_by`: a million integers take 19 ms, and a million short texts 47 ms.
- Put `parallel for` on the outer loop, with a function that computes one element. A parallel loop inside another one stays on one core.
- Give `gpu for` the loops that compute much with little data, and keep them one after the other.
- Try `--native` on the machine that will run the program.
