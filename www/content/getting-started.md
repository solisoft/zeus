# Getting started

To run an example without installing anything, try the [playground](/docs/playground). For a first project, follow the [CSV tutorial](/docs/tutorial) after installation.

To build native programs, Zeus needs `clang` 16 or later. On macOS, `xcode-select --install` brings it.

## Install

Run the following commands in Bash on Linux or a Mac with Apple silicon. For [Windows](#on-windows) use PowerShell. On other platforms, [build the compiler](#build-the-compiler).

```bash
case "$(uname -s)-$(uname -m)" in
  Linux-x86_64) asset=linux-amd64 ;;
  Linux-aarch64) asset=linux-arm64 ;;
  Darwin-arm64) asset=darwin-arm64 ;;
  *) asset= ;;
esac
mkdir -p "$HOME/.local/bin"
if [ -n "$asset" ]; then
  curl -fL "https://github.com/solisoft/zeus/releases/latest/download/zeus-$asset.tar.gz" | tar -xz -C "$HOME/.local/bin" zeus
fi
export PATH="$HOME/.local/bin:$PATH"
clang --version
zeus --version
```

Add the `export PATH` line to your shell profile to keep the command available in new terminals. If either version check fails, see [troubleshooting](/docs/command-line#troubleshooting).

### With mise, as on Omarchy

[mise](https://mise.jdx.dev) installs the same file and keeps it up to date:

```bash
mise use --global github:solisoft/zeus
sudo pacman -S --needed clang     # on Omarchy and Arch, which come without it
```

mise waits about a day before it takes a new release for the latest one. To have it at once, name it: `github:solisoft/zeus@1.4.1`.

### On Arch

`packaging/arch` of the [repository](https://github.com/solisoft/zeus) makes a package, `zeus-lang-bin`, with the compiler, `clang` and the plugin for Neovim. It is not in the AUR yet, where `zeus` is another program:

```bash
git clone https://github.com/solisoft/zeus
cd zeus/packaging/arch
makepkg -si
```

## Build the compiler

On another system, or for the current source, you need a Rust toolchain and nothing else:

```bash
git clone https://github.com/solisoft/zeus
cd zeus
cargo build --release
export PATH="$PWD/target/release:$PATH"
zeus --version
```

## On Windows

In PowerShell:

```text
curl.exe -fLO https://github.com/solisoft/zeus/releases/latest/download/zeus-windows-amd64.zip
Expand-Archive zeus-windows-amd64.zip -DestinationPath zeus
.\zeus\zeus.exe --version
```

Then put that folder on the `PATH`. Zeus needs two things there:

- `clang` from [LLVM](https://releases.llvm.org), on the `PATH`.
- The Build Tools for Visual Studio, with C++. They bring the linker and the C library.

What differs from the other systems:

- `zeus build` makes `hello.exe`, and `libstats.dll` with `--lib`. A C program links with the `libstats.lib` beside it.
- Paths can have `/` or `\`, and `File.glob` does not tell `A` from `a`.
- In a library, the threads of a `parallel for` do not stay for the next loop, so a short one gains less.
- `-g` keeps lines and names in the format of gdb and lldb, not in the one of Visual Studio.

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

Save this function in `stats.zs`. The `export` keyword makes it callable from another program.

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

Then call it [from Soli](/docs/soli), [from Python](/docs/python), [from Ruby](/docs/ruby) or [from C](/docs/c). The same file runs [in a browser](/docs/browser) with `--wasm`.

The language starts with its [basics](/docs/language), and [the demos](/docs/demos) show what it is for.
