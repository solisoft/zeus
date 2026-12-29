# Getting started

Zeus needs `clang` 16 or later. On macOS, `xcode-select --install` brings it.

## Install

Take the file for your system: `zeus-linux-amd64`, `zeus-linux-arm64` or `zeus-darwin-arm64`, for a Mac with an Apple processor.

```bash
curl -fL https://github.com/solisoft/zeus/releases/latest/download/zeus-linux-amd64.tar.gz | tar -xz zeus
mkdir -p ~/.local/bin && mv zeus ~/.local/bin/
zeus --version
```

This assumes that `~/.local/bin` is on your `PATH`.

## Build the compiler

On another system, or for the current source, you need a Rust toolchain and nothing else:

```bash
git clone https://github.com/solisoft/zeus
cd zeus
cargo build --release
./target/release/zeus --version
```

## Run a program

Put this in `hello.zs`. Statements at the top level run in order, so there is no `main` to write.

```zeus run
def greet(name: String) -> String
  "Hello #{name}"
end

print(greet("Zoé"))
```

```output
Hello Zoé
```

```bash
zeus run hello.zs      # compile and run
zeus build hello.zs    # leaves an executable called hello
```

## Read an error

The compiler reports a mistake with its place, a code and, when it knows one, a correction.

```zeus E0202
count = 3
count = 2.5
```

```error
error[E0202]: `count` is an Int, and this is a Float
 --> main.zs:2:9
  |
2 | count = 2.5
  |         ^^^
  = help: start `count` as a Float, as in `count = 0.0`, or convert with `.to_i`
```

Every code is explained in [Errors](/docs/errors). `zeus fix` applies the corrections that cannot change what the program does.

## Make a library

Mark a function with `export` to call it from another program:

```zeus
# Mean and standard deviation, written into `out`.
export def summary(xs: Float[], out: Float[]) -> Bool
  return false if xs.length == 0

  total = 0.0
  for x in xs
    total += x
  end
  mean = total / xs.length
  spread = 0.0
  for x in xs
    spread += (x - mean) * (x - mean)
  end
  out[0] = mean
  out[1] = (spread / xs.length).sqrt
  true
end
```

```bash
zeus build stats.zs --lib    # libstats.so, stats.h, stats.json
```

Then call it [from C](/docs/c) or [from Soli](/docs/soli).
