# Blood and Soli + Zeus over HTTP

This is a local price-analysis API benchmark for Linux. It measures the server
and its HTTP stack together. The apps accept the fixed benchmark inputs. They
are fixtures for loopback use, without authentication, persistence or general
input validation.

## Run

Use Python 3.9+, taskset, Go 1.21+, Rust, Clang, Soli 3.12.0 and Blood 0.0.28.
Put the tools on PATH. The first build fetches Blood's locked HTTP dependencies.
Run from the root of the Zeus repository.

```sh
cargo build --release
sh bench/http/build.sh
lscpu -e=CPU,CORE
python3 bench/http/run.py --server-cpus 2,3 --client-cpus 0,1,4,5
```

Choose disjoint physical cores for server and client. The defaults suit the
Ryzen 7 255 used for the published run. Ports 18741 and 18742 must be free.
The binaries, per-process logs and results.json are written to target/http.
Set ZEUS to select a different compiler during the build. Use --rounds 4
--duration 2s --clients 8 to reproduce the default load. Each run replaces
the previous results file on success.

## Work

- GET /health returns a JSON object with value 1.
- POST /total sums 4,096 prices in cents. The JSON body contains a prices
  array. Element i is 10000 + ((i*i + 37*i) mod 997), starting at zero.
- POST /risk uses the same body and returns the sum of squared differences
  between each price and the previous 1 to 128 prices where available.
  This is a workload for comparing compute costs, not a financial model.

Both POST handlers decode JSON, operate on signed 64-bit integers and return
a JSON object with the result in value. Blood uses its derived HTTP router
and typed JSON decoder. Soli uses MVC routes, the request JSON object and
one call into a native Zeus library per POST. Normal framework headers and
data conversion costs are included. No TLS, compression, database or disk I/O
is requested by the handlers.

## Measurements

The servers run one at a time with the same CPU affinity. Each starts fresh
per round, with alternating order across rounds. Soli uses two workers.
Blood uses http.serve defaults. The Go client gives each worker a separate
HTTP/1.1 transport with one outstanding request at a time. Every response,
including warm-up, must have status 200 and the expected value calculated
in Go. The risk reference iterates over prices first, the servers over lags.

Each endpoint warms up for 500 ms before the timed interval. Throughput
includes client validation and completion of outstanding requests. Latency
runs from client.Do through reading and closing the body, excluding the
subsequent JSON check. Percentiles use nearest ranks. The summary takes
the median of each metric across rounds. This closed-loop load measures
performance at a fixed concurrency and can be limited by client capacity.

VmRSS and VmHWM are in KiB from /proc for the server process alone. VmHWM
is cumulative since process startup. Use the final /risk sample of each round
for the peak across all three endpoints.

## Compare two Soli builds

Build the same Soli revision with and without a change, keeping Cargo features,
compiler and profile identical. After the usual build step, pass the two binary
paths to the runner.

```sh
python3 bench/http/run.py --soli-pair /path/to/before/soli /path/to/after/soli
```

Both processes use the same routes, port, native library and input. Only one
runs at a time. This mode writes target/http/soli-pair.json and leaves the
Blood results intact. Compare /health as a control for scheduling noise.

## Compare network scheduling on Linux

```sh
python3 bench/http/run.py --compare-worker-io --rounds 3
```

This runs Blood, Soli + Zeus with `SOLI_WORKER_IO=0` and the same Soli
binary with `SOLI_WORKER_IO=1`. The two HTTP workers read their connections
directly in the latter mode, which also starts a separate realtime worker.
Both configurations have the same CPU allocation. Choose a multiple of three
rounds so that each server takes each starting position equally often.

The output goes to `target/http/worker-io.json`. Check the
`Soli+Zeus-IO-*.log` startup lines for "reading their own connections".
This option is for production mode on Linux. Compare tail latency and peak
RSS alongside throughput before choosing a setting for an application.

## Local development results

[Local comparison data](local-comparison.json) records two separate experiments
using Soli builds from `a905d7565` with `--release --no-default-features`.
The [installed version results](../../www/public/http-worker-io.json) use
Soli 3.12.0 with its distribution features.

In the first experiment, both binaries include the JSON parser change.
Sharing request field names and reducing controller copies changed median
throughput by −1.8% on /health, +4.7% on /total and +2.1% on /risk across
six rounds. Median peak RSS fell from 47.80 to 39.83 MiB.

In the second experiment, the modified Soli binary ran with both network
settings. The median throughput over three rounds was as follows.

| Route | Blood | Soli + Zeus | Soli + Zeus with worker I/O |
|---|---:|---:|---:|
| /health | 157291 | 98953 | 130197 |
| /total | 23343 | 19026 | 22260 |
| /risk | 3690 | 5904 | 6182 |

Worker I/O raised peak RSS from 39.99 to 41.02 MiB. Blood used 2.88 MiB.
Use the same feature set on both sides when measuring a code change.

## Reduce resident code pages on Linux

This optional experiment requires a Soli source checkout with its Cargo.lock,
the HTTP fixture above and a free port 18742. Tested on x86-64 GNU/Linux
with Rust 1.99.1 and its bundled LLD, Python 3.14 (use 3.12+) and LLVM 23
with llvm-profdata, llvm-cxxfilt and llvm-nm on PATH. Use a matching LLVM
major version. Allow disk space for two temporary Cargo builds.

```sh
python3 bench/http/build_low_rss.py ../lang
python3 bench/http/run.py --soli-pair target/http/low-rss/baseline target/http/low-rss/soli --rounds 4
```

The first command profiles startup and one request per route with two workers
and three prices. Only the training build uses instrumentation and size
optimization for the solilang package. The script matches the recorded
function order to release symbols by demangled name. It links the same
release objects twice with default features disabled, grouping frequently
accessed code pages in the second executable. Neither executable contains
profiling instrumentation. Both stay under target/http/low-rss.

The second command uses the full 4,096-price payload and writes
target/http/soli-pair.json. Each process has a startup sample 500 ms after
the port opens and an idle sample 500 ms after the last route. These appear
on the first and last rows respectively. Linux reports approximate counters
in KiB. VmHWM is the cumulative peak. RssFile includes shared libraries and
reclaimable code pages. RssAnon includes the heap and stacks. A drop in
RssFile need not translate to equivalent savings per process on a shared host.

## Plain HTML and Markdown folders

Run this independently of Blood, Go and the Zeus library. Supply any number
of local Soli executables. To compare the two layouts on the current source
after building them above, use the following command.

```sh
python3 bench/http/files_rss.py target/http/low-rss/baseline target/http/low-rss/soli
```

The script measures a fresh folder with only index.html or index.md, then
adds sum.html.slv and checks that the first request evaluates 20 + 22.
The three samples are taken 250 ms after connection, the index response and
the template response. Results go to target/http/files-rss.json.

The [published folder samples](../../www/public/files-rss.json) also include
the earlier build (dispatch) that initialized its interpreter at startup.
The lazy build defers that work. The lazy-ordered build relinks the same
objects using the HTTP training profile collected before the folder change.
Function order and Linux page residency can vary across builds and runs.

### Train on folders without building the HTTP fixture

Use the Linux toolchain from the resident memory experiment. The `--files`
option creates its own index.html, notes.md and sum.html.slv. Training requests
them in that order. The current folder build also uses LLD -O2 to merge
string suffixes. The original six-round comparison below predates this flag
and the incremental Markdown renderer. This mode needs neither the API fixture
nor Blood, Go or Zeus. Leave port 18742 free.

```sh
python3 bench/http/build_low_rss.py ../lang --files
python3 bench/http/files_rss.py target/http/low-rss-files/baseline target/http/low-rss-files/soli --rounds 6
```

The [six-round comparison](../../www/public/files-profile.json) includes
the previous release layout (lazy), the previous HTTP layout (lazy-ordered),
the release layout without SoliDB client warmup for files (plain), and the
same objects linked in folder profile order (low-rss-files). Each
latency_ms measures the first request through the last response byte on
an established loopback connection, excluding the delay before RSS sampling.

## SQL adapter footprint

For the [SQL measurements](../../www/public/sql-footprint.json), build two
binaries from one Soli checkout. The sample names are plain and sql-cost.
Keep separate target directories so both binaries remain available.

```sh
cargo build --manifest-path ../lang/Cargo.toml --locked --release --no-default-features --bin soli --target-dir target/http/no-sql
cargo build --manifest-path ../lang/Cargo.toml --locked --release --no-default-features --features sql --bin soli --target-dir target/http/with-sql
stat -c '%s %n' target/http/{no-sql,with-sql}/release/soli
python3 bench/http/files_rss.py target/http/{no-sql,with-sql}/release/soli --rounds 6
```

The MVC samples used the Soli fixture with two workers, SOLI_WORKER_IO=0
and no SQL configuration. We sampled /proc 500 ms after launch and 250 ms
after validating the first GET /health, alternating build order for six rounds.
This comparison predates the Markdown renderer change below.

The Soli feature names are sqlite, mysql and postgres. Enable just the
adapters you use. The core preset also enables the native SoliDB driver.
In the tested lockfile, solidb-client pulls rusqlite into that dependency
graph for its sync store. Compiling that dependency does not establish how
much SQLite code survives linking. Use the following in the Soli repository
to inspect the graph for your own build.

```sh
cargo tree --locked -p solilang --no-default-features --features core --edges normal -i rusqlite
```

## Larger Markdown documents

```sh
python3 bench/http/files_rss.py path/to/before/soli path/to/after/soli --sections 1024 --rounds 6
```

Each section contains a heading and eight paragraphs with a link, bold
text and inline code. The program checks the heading and emphasis counts,
compares the rendered article across binaries, and writes markdown-rss.json
in target/http. Use static.VmHWM for the peak through the index response.
The file age and temporary folder name outside the article vary between runs.
The [published samples](../../www/public/markdown-rss.json) compare plain
(before) and stream (after) with the same release settings and no SQL adapters.

[Four rounds with the folder layout](folder-comparison.json) compare
low-rss-files (previous) with stream-final (incremental renderer, updated
training and LLD -O2). The median peak on the 1,024-section document fell
from 41.40 to 30.61 MiB and the first GET from 20.72 to 14.45 ms. On the tiny
index, HTML changed from 9.42 to 9.39 MiB and Markdown from 9.84 to 9.92 MiB.
These runs combine source and layout changes, so use the default layout
comparison above to isolate the renderer change.
