# Performance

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

## What the checks cost

Array bounds are always checked, and it barely shows: a simple loop checks them [once before it starts](/docs/internals#how-an-index-is-checked), and the processor predicts the others.

The overflow check shows in `dot`, where it stops the compiler from adding several integers at once. `fib` is nothing but calls and additions, and C with the same check takes 339 ms. Zeus gains that back by copying a small recursive function into itself, which saves most of the calls.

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

A call costs about 110 ns, plus the copies. So move a whole loop to Zeus and not its body, and keep scratch arrays inside. Expect less from a function that only computes on integers, because Soli compiles it too.

## On several cores

The Mandelbrot set, 1200 by 800, with [`parallel for`](/docs/language#several-cores). The processor has 8 cores, and 16 threads.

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

The same program with [`gpu for`](/docs/language#the-graphics-card), on the 16 threads, on the card, then on the card in a browser. It is the small one inside this processor, a Radeon 780M. The arrays are there already, and stay there.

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

A small transformer in Zeus writes [as fast as the same one in C](/docs/model#compared-with-c): 4,685 characters a second against 4,806.

[A real one](/docs/model#a-model-that-answers), Qwen3 0.6B in 8 bits, against Ollama 0.40.19 with the same file, on the same card:

| | Zeus, 8 cores | Zeus, card | Ollama, card |
|---|---:|---:|---:|
| Writes, pieces a second | 62 | 86 | 99 |
| Reads a text of 575 pieces, pieces a second | 123 | 1,700 | 3,400 |
| Opens the model | 0.35 s | 0.5 s | 0.6 s |

Ollama is faster at both. To write a piece, the card reads all the 634 MB of the model, and its memory sets the pace: these reads take 9 of the 11.6 ms in Zeus. To read a text, it takes up to 256 pieces at a time and computes more than it reads: Ollama does that twice as fast.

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
- Use [blocks](/docs/language#blocks) freely: `map`, `reduce` or your own function with a block run as fast as the loop written by hand. Each `map` or `filter` of a chain makes an array, so one loop is faster than a long chain.
- Sort with `sort` and `sort_by`: a million integers take 19 ms, and a million short texts 47 ms.
- Put `parallel for` on the outer loop, with a function that computes one element. A parallel loop inside another one stays on one core.
- Give `gpu for` the loops that compute much with little data, and keep them one after the other.
- Try `--native` on the machine that will run the program.
