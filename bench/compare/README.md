# C, Rust, Blood and Zeus

Use a 64-bit Linux host with Python 3, Clang, Rust and
[Anomaly's Blood](https://blood-lang.org/) on PATH. Tested with Blood 0.0.28.
From the repository root:

```sh
cargo build --release
python3 bench/compare/run.py --runs 8 --json target/comparison.json
```

Set BLOOD or ZEUS to select a compiler executable. Zeus defaults to
target/release/zeus. The JSON file is optional. It records compiler versions,
the platform and every timed sample in milliseconds.

| Program | Work | Expected stdout |
| --- | --- | ---: |
| fib | Naive recursive Fibonacci of 40 | 102334155 |
| sieve | Count primes through 50,000,000 with one byte per flag | 3001134 |
| dot | Update one element and compute a 4,096-element i64 dot product 100,000 times | 4134993658 |
| mandel | Sum escape iterations on a 1,000 × 600 grid, capped at 100, binary64 | 18205384 |

The first three programs reuse the C and Zeus sources in the parent directory.
Mandelbrot uses the same calculation as the kernels suite with a single pass
so that all four executables use the same external timer.

The runner builds all binaries first. It uses Clang -O2 with FP contraction
off, rustc opt-level=2, Blood --release --opt 2 and the default optimized
Zeus build. Each compiler keeps its own runtime checks, including Zeus
integer overflow checks. These are end-to-end comparisons of the programs
with these settings. They do not isolate code generation.

Each case starts with one untimed warm-up per language. The first language
rotates each round. Use a multiple of four rounds to balance order. Times
include process startup, allocation, computation, output and exit. The
runner checks the integer answer every time and stops on a mismatch.
Compare medians on an idle machine and inspect the raw samples for noise.
