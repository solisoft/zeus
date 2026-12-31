# Native benchmarks

How long does the same calculation take in C, Rust, Blood and Zeus? On this machine the largest difference was in the integer dot product. Zeus took 65 ms and the other three took 112 to 114 ms. For Mandelbrot, all four medians fell within half a millisecond of each other.

## Time per program

Median of eight runs in milliseconds. Lower is better. Each program has its own scale.

| Program | C | Rust | Blood | Zeus |
| --- | ---: | ---: | ---: | ---: |
| Fibonacci | 210.16 | 208.48 | 319.27 | 181.71 |
| Prime sieve | 241.98 | 247.19 | 257.35 | 225.49 |
| Dot product | 114.36 | 114.45 | 112.04 | 64.76 |
| Mandelbrot | 35.57 | 35.73 | 35.72 | 36.04 |

[All 128 timings and compiler versions (JSON)](/benchmarks.json) · [Benchmark sources](https://github.com/solisoft/zeus/tree/main/bench/compare)

## What the programs do

- **Fibonacci** computes the 40th term recursively without saving earlier answers. Each program prints 102334155.
- **Prime sieve** counts the 3001134 primes up to 50 million with one byte per flag. Each prime starts crossing out multiples at its square.
- **Dot product** changes one element before each of 100,000 products of two 4,096-element arrays of 64-bit integers. The sum is 4134993658.
- **Mandelbrot** counts up to 100 iterations per point on a 1,000 × 600 grid using double precision. The total is 18205384.

The dot product uses small nonnegative values. Zeus can [check all the operands together](/docs/internals#what-else-a-loop-checks-once) and let the processor multiply several pairs at once. Large or negative inputs can send it back to the ordinary checked loop. The speedup depends on the data.

For Mandelbrot the individual runs overlap. C took 35.33 to 36.23 ms and Zeus took 35.62 to 36.92 ms. A close result like this can change with the load on the machine.

## How we measured

The host ran x86-64 Linux on an AMD Ryzen 7 255. We compiled all 16 executables before timing any of them.

- C used Clang 23.1.8 with `-O2 -ffp-contract=off`.
- Rust used rustc 1.99.1 with `-C opt-level=2`.
- [Blood](https://blood-lang.org/) 0.0.28 used `--release --opt 2`.
- Zeus used Clang 23.1.8 and the default overflow checks. We built it from the source that follows 1.3.0, which has the faster [dot product](/docs/internals#what-else-a-loop-checks-once). With the 1.3.0 release the dot product takes about 133 ms, and Mandelbrot 39.

Each program ran once to warm up. The runner then rotated the starting language each round so that every language went first twice. It timed each process from launch to exit, including allocation and output, and checked the answer every time. The [Performance](/docs/performance) page uses a different protocol and reports best times.

## Run it yourself

From the [Zeus repository](https://github.com/solisoft/zeus), with Python 3, Rust, Clang and Blood on your path, run

```bash
cargo build --release
python3 bench/compare/run.py --runs 8 --json target/comparison.json
```

The runner uses `target/release/zeus` and looks for `blood` on your path. Set `ZEUS` or `BLOOD` to choose another executable. Use a multiple of four rounds to balance the order. The [runner and instructions](https://github.com/solisoft/zeus/tree/main/bench/compare) include the Rust and Blood sources. The [parent directory](https://github.com/solisoft/zeus/tree/main/bench) holds the shared C and Zeus programs.
