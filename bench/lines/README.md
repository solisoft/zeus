# A program of 500,000 lines, in Zeus and in Rust

`run.py` writes the same kind of program in both languages, then times each compiler on it. A block is a struct with two methods, and five functions that fill an array, go through it, count in a hash and make texts. 20 blocks make a file of about 1,200 lines. In Rust, the files are one crate, then 16 crates that need nothing from each other.

```sh
cargo build --release
python3 bench/lines/run.py --lines 500000 --json target/lines.json
```

It takes 10 to 15 minutes, 5 GB of memory and 10 GB of disk. `--lines 20000 --runs 1` takes 15 seconds. `--also NAME=PATH` adds another version of Zeus, and `--only` and `--ways` keep some of the compilers and some of the builds.

- `check` reports the mistakes and writes no program: `zeus check` and `cargo check`.
- `debug` is a first build without optimisation, from empty caches: `zeus build -O0` and `cargo build`, without what a debugger needs.
- `edited` is that build again after one number has changed in one function.
- `optimised` is a build from empty caches: `zeus build` and `cargo build --release` with `opt-level = 2`.

The compilers take turns, and the best run counts. Each one keeps its cache in the work folder, so neither `~/.cache/zeus` nor another `target` helps it. The JSON file has every run, with the seconds of processor, the memory of the largest process, and how many processors other programs kept busy meanwhile. Above 2 of them, or the number that `--others` gives, the run is done again, up to five times.

The programs have the same number of lines, so not exactly the same number of blocks: the two languages do not print the same sum here. With the same blocks, they do.
