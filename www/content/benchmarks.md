# Native benchmarks

How long does the same calculation take in C, Rust, Blood and Zeus? On this machine the largest difference was in the integer dot product. Zeus took 65 ms and the other three took 112 to 114 ms. For Mandelbrot, all four medians fell within half a millisecond of each other.

These results use the source that became Zeus 1.4.0. See [compiler versions and flags](#how-we-measured) before comparing a local run, or [repeat the benchmark](#run-it-yourself).

For the cost of serving a request, see [Blood and Soli + Zeus over HTTP](#http-api). For the time that the compilers take, see [half a million lines in Zeus and in Rust](#compiling-half-a-million-lines).

## Time per program

Median of eight runs in milliseconds. Lower is better. Each program has its own scale.

| Program | C | Rust | Blood | Zeus |
| --- | ---: | ---: | ---: | ---: |
| Fibonacci | 210.16 | 208.48 | 319.27 | 181.71 |
| Prime sieve | 241.98 | 247.19 | 257.35 | 225.49 |
| Dot product | 114.36 | 114.45 | 112.04 | 64.76 |
| Mandelbrot | 35.57 | 35.73 | 35.72 | 36.04 |

[All 128 timings and compiler versions (JSON)](/benchmarks.json) · [Benchmark sources](https://github.com/solisoft/zeus/tree/main/bench) · [Runner](https://github.com/solisoft/zeus/blob/main/bench/compare/run.py)

## What the programs do

- **Fibonacci** computes the 40th term recursively without saving earlier answers. Each program prints 102334155.
- **Prime sieve** counts the 3001134 primes up to 50 million with one byte per flag. Each prime starts crossing out multiples at its square.
- **Dot product** changes one element before each of 100,000 products of two 4,096-element arrays of 64-bit integers. The sum is 4134993658.
- **Mandelbrot** counts up to 100 iterations per point on a 1,000 × 600 grid using double precision. The total is 18205384.

Compare the dot product implementations in [dot.c](https://github.com/solisoft/zeus/blob/main/bench/dot.c), [dot.zs](https://github.com/solisoft/zeus/blob/main/bench/dot.zs), [dot.rs](https://github.com/solisoft/zeus/blob/main/bench/compare/dot.rs) and [dot.blood](https://github.com/solisoft/zeus/blob/main/bench/compare/dot.blood).

The dot product uses small nonnegative values. Zeus can [check all the operands together](/docs/internals#what-else-a-loop-checks-once) and let the processor multiply several pairs at once. Large or negative inputs can send it back to the ordinary checked loop. The speedup depends on the data.

For Mandelbrot the individual runs overlap. C took 35.33 to 36.23 ms and Zeus took 35.62 to 36.92 ms. A close result like this can change with the load on the machine.

## How we measured

The host ran x86-64 Linux on an AMD Ryzen 7 255. We compiled all 16 executables before timing any of them.

- C used Clang 23.1.8 with `-O2 -ffp-contract=off`.
- Rust used rustc 1.99.1 with `-C opt-level=2`.
- [Blood](https://blood-lang.org/) 0.0.28 used `--release --opt 2`.
- Zeus used Clang 23.1.8 and the default overflow checks. We built it from the source that became 1.4.0, which has the faster [dot product](/docs/internals#what-else-a-loop-checks-once). With 1.3.0 the dot product takes about 133 ms, and Mandelbrot 39.

Each program ran once to warm up. The runner then rotated the starting language each round so that every language went first twice. It timed each process from launch to exit, including allocation and output, and checked the answer every time. The [Performance](/docs/performance) page uses a different protocol and reports best times.

## Run it yourself

From the [Zeus repository](https://github.com/solisoft/zeus), with Python 3, Rust, Clang and Blood on your path, run

```bash
cargo build --release
python3 bench/compare/run.py --runs 8 --json target/comparison.json
```

The runner uses `target/release/zeus` and looks for `blood` on your path. Set `ZEUS` or `BLOOD` to choose another executable. Use a multiple of four rounds to balance the order. The [runner and instructions](https://github.com/solisoft/zeus/tree/main/bench/compare) include the Rust and Blood sources. The [parent directory](https://github.com/solisoft/zeus/tree/main/bench) holds the shared C and Zeus programs.

## Compiling half a million lines

How long does a very long program take to compile? This one has 500,000 lines in 417 files: 8,300 times a struct with its methods, a few loops, an array, a hash and some texts. The same thing is written in Rust with as many lines, as one crate, then as 16 crates that do not depend on each other. A build starts from empty caches, except the one after an edit, where a number has changed in one function.

| | Zeus 1.4.1 | Zeus | Zeus in Zeus | Rust, 1 crate | Rust, 16 crates |
|---|---:|---:|---:|---:|---:|
| Check only | 5.8 s | 1.3 s | 0.6 s | 24.0 s | 3.1 s |
| First build, not optimised | 13.9 s | 6.2 s | 6.3 s | 39.5 s | 7.1 s |
| After an edit | 12.4 s | 3.2 s | 2.8 s | 9.0 s | 0.8 s |
| First build, optimised | 27.9 s | 19.7 s | 20.4 s | 60.0 s | 27.3 s |

Seconds on the clock, the best of two runs on 16 threads. "Zeus" is the source that comes after 1.4.1, and "Zeus in Zeus" is [the compiler written in Zeus](/docs/internals#a-compiler-in-zeus), which you do not install.

- **After an edit, 16 crates of Rust are the fastest.** Cargo only looks at the crate that changed, and keeps what rustc knew of it. Zeus reads and checks the whole program each time, then compiles the part that changed.
- **Most of an optimised build is LLVM**, in both languages. It takes 231 s of processor in Zeus, and 339 to 385 in Rust.
- **Zeus 1.4.1 compared each name with all the functions.** With 20,000 lines nobody sees it: both versions check them in 0.05 s.
- **Memory**: the largest process of an optimised build takes 0.9 GB in Zeus, and 4.8 in Rust with one crate. With 16 crates it takes 0.4, and several run at once. The compiler in Zeus takes 3.9, because it frees nothing before its end.

A program made by a script says nothing of yours: this one has no dependencies, no macros of its own and hardly any generic function, and they often take a large part of the time in Rust.

The host is the one of the other native programs, with Clang 23.1.8 and rustc 1.99.1. The unoptimised builds have no information for a debugger, and `opt-level` is 2 in the optimised ones. A run is done again when other programs keep more than two processors busy. To repeat it, in 10 to 15 minutes:

```bash
cargo build --release
python3 bench/lines/run.py --lines 500000 --json target/lines.json
```

[All the runs, with the time of processor and the memory (JSON)](/lines-benchmarks.json) · [Script and explanations](https://github.com/solisoft/zeus/tree/main/bench/lines)

## HTTP API

Blood served more requests per second for a health check and a JSON sum. With the same JSON input and more arithmetic, Soli + Zeus handled 53% more requests per second than Blood. The measurements include routing and response serialization.

| Path | Server | Requests/s | p50 ms | p95 ms | p99 ms |
|---|---|---:|---:|---:|---:|
| `/health` | Blood | 156838 | 0.042 | 0.082 | 0.230 |
| `/health` | Soli+Zeus | 99813 | 0.070 | 0.136 | 0.263 |
| `/total` | Blood | 23311 | 0.350 | 0.524 | 0.642 |
| `/total` | Soli+Zeus | 16565 | 0.445 | 0.956 | 1.542 |
| `/risk` | Blood | 3650 | 2.365 | 2.912 | 3.763 |
| `/risk` | Soli+Zeus | 5569 | 1.416 | 1.677 | 2.166 |

Both servers return a JSON object with one integer. `GET /health` returns 1. Both POST requests send 4,096 prices in cents in a 24,588-byte JSON body. `/total` adds them. `/risk` sums squared differences between each price and up to 128 preceding prices. The [Soli controller](/docs/soli#http-and-zeus) passes the entire array to Zeus once per POST. Blood uses its typed HTTP router and JSON decoder.

Median peak resident memory across the four server runs was **2.89 MiB for Blood** and **46.35 MiB for Soli + Zeus**. Linux reports the peak for each server process over all three routes. The client runs separately.

On a Ryzen 7 255 running Linux, each server had the same two CPU cores. Blood 0.0.28 used `--release --opt 2`. Soli 3.12.0 ran two workers and loaded a native library built with the source that became Zeus 1.4.0 and Clang 23.1.8. The Go client used four separate cores and eight persistent HTTP/1.1 connections on loopback. Each request waited for the previous response on its connection. There was no TLS, authentication or database.

Each table cell is the median of four rounds with alternating server order. Each route ran for two seconds after a half-second warm-up. The client checked all 2,445,983 timed responses against independent calculations. These figures describe this API and concurrency level. They do not isolate the cost of the JSON decoder or predict performance with a database.

[Download the 24 samples](/http-benchmarks.json) or [inspect both servers and the load generator](https://github.com/solisoft/zeus/tree/main/bench/http). To repeat the run, use Linux with the tools above, Go 1.21 or later, Soli 3.12.0 and `taskset`. Choose separate physical cores with `lscpu -e=CPU,CORE`.

```bash
cargo build --release
sh bench/http/build.sh
python3 bench/http/run.py --server-cpus 2,3 --client-cpus 0,1,4,5
```

## HTTP worker I/O on Linux

In production mode on Linux, `SOLI_WORKER_IO=1` lets Soli workers read their own connections. A short action can answer without handing the request to another thread. This setting also starts a separate realtime worker for WebSockets and LiveView. The CPU budget stays at two cores.

We ran a separate comparison with the installed Soli 3.12.0 binary, using the same API and client settings as above. The three servers took turns going first. Each number is the median throughput in requests per second over three rounds.

| Path | Blood | Soli + Zeus | Soli + Zeus with worker I/O |
|---|---:|---:|---:|
| `/health` | 157099 | 100158 | 137726 |
| `/total` | 23691 | 16524 | 18797 |
| `/risk` | 3640 | 5609 | 5884 |

The largest gain was on `/health` (+37.5%). Its throughput with worker I/O ranged from 119764 to 138503 requests/s. For `/total`, p95 latency fell from 1.157 to 0.500 ms. For `/risk`, it rose from 1.646 to 1.797 ms. Median peak server memory rose from 46.38 to 47.93 MiB. Check the latency of your slowest actions before adopting this setting.

After building the [HTTP benchmark](#http-api), run the comparison from the repository root.

```bash
python3 bench/http/run.py --compare-worker-io --rounds 3
```

[Download all 27 samples](/http-worker-io.json) including latency percentiles and process memory.

## Resident memory of a small HTTP app

Grouping functions used together reduced median peak RSS from **39.93 to 25.37 MiB** (−36.5%). Both executables came from identical release objects for the local Soli development build with default features disabled. This experiment used two workers, worker I/O disabled, the same Zeus library and four alternating rounds. The distribution build above has a different feature set.

| Median per process | Original | Reordered |
|---|---:|---:|
| Before requests | 36.84 MiB | 21.71 MiB |
| Peak over all routes | 39.93 MiB | 25.37 MiB |
| 500 ms after load | 39.73 MiB | 25.15 MiB |
| File-backed pages after /risk | 31.97 MiB | 17.39 MiB |
| Anonymous pages after /risk | 7.76 MiB | 7.76 MiB |

The change reduces the number of code pages Linux brings into memory. Both binaries still occupy about 58 MiB on disk. Median throughput changed by −1.0% on /health, +0.6% on /total and +0.6% on /risk. The largest latency regression was on /total, where median p99 rose from 1.343 to 1.731 ms. Check tail latency on your workload before adopting the layout.

[Download the 24 samples](/http-memory.json) or follow the build instructions in `bench/http/README.md`.
