# Zeus

A compiled sibling of [Soli](https://github.com/solisoft/soli_lang) for low-level work. Soli keeps the web:
routes, models, views, interfaces, calls to AI models. Zeus takes what has to be
fast: loops over large arrays, parsers, codecs, numeric kernels.

The syntax is Soli's. The rest is not: every type is known before the program
runs, memory lives in arenas with no garbage collector, and LLVM produces the
machine code.

```ruby
struct Point
  x: Float
  y: Float
end

def length(points: Point[]) -> Float
  total = 0.0
  for i in 1...points.length
    dx = points[i].x - points[i - 1].x
    dy = points[i].y - points[i - 1].y
    total += (dx * dx + dy * dy).sqrt
  end
  total
end

print(length([Point.new(0.0, 0.0), Point.new(3.0, 4.0)]))   # 5
```

## Use it

The [releases](https://github.com/solisoft/zeus/releases) have the compiler for
Linux, macOS and Windows. To build it takes Rust and no other dependency. Either way it
needs `clang` 16 or later at run time.

```bash
cargo build --release             # target/release/zeus
zeus run examples/tour.zs         # compile and run
zeus build examples/tour.zs       # an executable
zeus build examples/stats.zs --lib    # libstats.so (.dylib on macOS, .dll on Windows), stats.h, stats.json
zeus build examples/pixels.zs --wasm  # pixels.wasm, and pixels.js that loads it
zeus check file.zs --json         # errors, for a tool to read
zeus test                         # the tests of every file from here on
zeus fix file.zs                  # apply the corrections that are safe
zeus fmt file.zs                  # one layout for every program
zeus context file.zs name         # what is needed to change one function
zeus lsp                          # the language server, for an editor
```

It is tested on Linux, macOS and Windows. From version 1.0 on, a program keeps its meaning:
the [specification](www/content/specification.md) says what will not change.
`Zeus.load`, which opens a library from Soli, is in Soli 3.12 and later.
For Ruby 3.1 and later, the [zeus-lang gem](www/content/ruby.md) reads the same
library. [Count bytes from Ruby](www/content/ruby.md#counting-bytes) and
[repeat the measurements](bench/histogram.rb) with and without YJIT.

## Read more

Start with [installation](www/content/getting-started.md) and the
[15-minute CSV tutorial](www/content/tutorial.md). The [documentation site](https://zeus.solisoft.net/)
includes an interactive playground and a searchable standard library generated
from the specification.

- [Cookbook](www/content/cookbook.md) for standalone examples
- [Choose a host](www/content/integrations.md) for data transfer and error handling
- [Language](www/content/language.md), with the differences from Soli and what
  is missing
- [Specification](www/content/specification.md): the exact rules, the grammar and
  the list of all the functions
- [Memory](www/content/memory.md): arenas, and what the compiler refuses
- [Several cores](www/content/cores.md) and
  [the graphics card](www/content/graphics-card.md)
- [From Soli](www/content/soli.md), [from Python](www/content/python.md), [from Ruby](www/content/ruby.md) and
  [from C](www/content/c.md)
- [In the browser](www/content/browser.md), compiled to WebAssembly, with
  [demos](https://zeus.solisoft.net/docs/demos)
- [Command line](www/content/command-line.md) and [errors](www/content/errors.md)
- [Editors](www/content/editors.md): the language server, Neovim and VS Code
- [Run a language model](www/content/model.md), or
  [train your own](www/content/train.md)
- [Native benchmarks against Blood, Rust and C](www/content/benchmarks.md) and [runner](bench/compare/README.md)
- [Performance](www/content/performance.md): about the speed of C, except in
  loops over integers while the overflow check is on
- [Inside the compiler](www/content/internals.md)
- [Changelog](www/content/changelog.md)

## Work on it

```bash
cargo test --release     # needs clang; also asks `soli` when it is installed
cargo fmt -- --check && cargo clippy --all-targets -- -D warnings
python3 tests/random/run.py --seconds 60    # programs written at random
```

Source goes through `source` → `lexer` → `parser` (`ast`) → `check` (`ir`) → `codegen` →
clang, with the C of `src/runtime` beside it.

`cargo test` also compiles and runs the examples of the documentation. The site
is a Soli application without a database:

```bash
www/deploy/build-demos   # the libraries that the pages call, with `zeus` on the path
cd www
soli serve . --dev       # http://localhost:5011
soli test --no-coverage
```

## Licence

MIT, see [LICENSE](LICENSE). The fonts in `www/public/fonts` are under the SIL
Open Font License; their licences are beside them. The face in
`www/public/images/zeus.webp` comes from a photograph of the Zeus of Otricoli in
the public domain (Jastrow, Wikimedia Commons).
