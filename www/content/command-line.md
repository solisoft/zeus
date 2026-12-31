# Command line

Start with [checking a file](#check), [running tests](#test), [debugging a program](#debug-and-profile) or [troubleshooting](#troubleshooting).

```help
zeus — a compiled sibling of Soli for low-level work

  zeus run FILE.zs [ARGUMENTS]     compile and run
  zeus build FILE.zs [-o OUT]      compile to an executable
  zeus build FILE.zs --lib         compile to a shared library, with its C
                                   header and a JSON manifest beside it
  zeus build FILE.zs --wasm        compile to WebAssembly, with a JavaScript
                                   module beside it that loads it
  zeus test [PATH...]              run the tests of these files and folders,
                                   or of all that is in this one
  zeus check FILE.zs [--json]      report errors, without compiling
  zeus fix FILE.zs                 apply the corrections that are safe
  zeus fmt FILE.zs... [--check]    put spaces, indentation and empty lines in
                                   order, or only name the files to change
  zeus context FILE.zs NAME [--json]
                                   what is needed to change one function
  zeus lsp                         the language server, for an editor

Options of test:
  --filter TEXT   only the tests whose name has this text
  --jobs N        how many run at the same time (one for each core)
  --json          what happened, for a tool

Options of run, build and test:
  --wrap       integer overflow wraps instead of stopping the program
  --native     use every instruction of this processor (not portable)
  -g           keep the lines and the variables for a debugger or a profiler
  -O0          do not optimise: every variable can be read, and it runs slowly
  --emit-ir    print the LLVM IR and stop
```

Every command exits with 0 when all went well and 1 otherwise. `zeus run` exits with the program's own code.

What was compiled is kept in `~/.cache/zeus`, so [only what changed](/docs/performance#how-long-it-takes-to-compile) is compiled again. The folder can be deleted at any time.

What follows the file of `zeus run` is for the program, which finds it in [`System.argv`](/docs/texts#files-input-and-arguments). The options of `zeus` go before, and `--` ends them:

```bash
zeus run count.zs prices.csv --all     # the program gets prices.csv and --all
zeus run -O0 count.zs -- -g            # and here -g
```

In a terminal, errors have the colors of its theme. They are plain in a file or a pipe, and everywhere when the variable [`NO_COLOR`](https://no-color.org) of the environment is set.

## Check

`zeus check` is the fast one: it needs no `clang`. With `--json` it prints one object for a program to read, on one line. Here it is laid out for this source:

```zeus E0302 json
let names: String[] = []
arena
  names.push("line #{1}")
end
```

```json
{
  "file": "main.zs",
  "ok": false,
  "diagnostics": [
    {
      "code": "E0302",
      "message": "this value may be freed before `names`, which would still point at it",
      "file": "main.zs",
      "span": { "start": 44, "end": 55, "line": 3, "column": 14 },
      "help": "`push_copy` copies the string to where the array lives",
      "fix": {
        "span": { "start": 39, "end": 43, "line": 3, "column": 9 },
        "replacement": "push_copy",
        "safe": true
      }
    }
  ]
}
```

`start` and `end` are byte offsets in the `file` beside them, which may be [an imported one](/docs/language#several-files), so a tool can apply `fix` by replacing that range. `help` and `fix` are left out when there is none.

The [tests](/docs/tests#tests) of the file are checked too.

In an editor, `zeus lsp` gives the same errors while you write, and more. [Editors](/docs/editors) shows how to start it.

## Test

`zeus test` runs the [tests](/docs/tests#tests) of a file, of the files of a folder, or of every `.zs` file from here on. It only shows the tests that fail, and those that print something:

```zeus test mean.zs
def mean(xs: Float[]) -> Float
  xs.sum / xs.length
end

test("the mean of two numbers") do
  assert_eq(mean([1.0, 2.0]), 1.5)
end

test("the mean of nothing") do
  assert_eq(mean([]), 0.0)
end
```

```output
FAIL mean.zs (2 tests, 1 failed)

  the mean of nothing
    expected 0, got NaN
    --> mean.zs:10:3
    10 | assert_eq(mean([]), 0.0)

2 tests, 1 failed, in 60 ms
```

Each test runs in a program of its own, on all the cores. So a test can stop, recurse without end or call `exit`, and the others still run. One that takes more than 60 seconds is stopped. Two tests that write the same file can disturb each other: give each its own, or add `--jobs 1`.

The tests run in the folder where you are, and see the same environment. The options of `zeus run` work here: with `--wrap` or `--native`, the tests check the program that you will build.

With `--json`, the result is one object on one line. `ok` is true when all passed, and `files` has the tests of each file with their `name`, `line`, `ok`, `ms` and `output`. A test that failed has an `error` with its `message`, `file`, `line` and `column`. A file that does not compile has what `zeus check --json` says, under `check`.

The command ends with status 1 when a test fails, when a file does not compile, or when there is no test. That is all a continuous integration job needs:

```bash
zeus test
```

## Debug and profile

With `-g`, gdb, lldb and perf know the lines and the names of a program. It runs as fast as without, except for small recursive functions, which are no longer copied into themselves.

```bash
zeus build program.zs -g
perf record -g ./program
perf report
```

To look at variables, add `-O0`: optimised code keeps few of them. A failed check goes through `zs_fail`, so a breakpoint there stops on the line at fault, with everything still in place:

```bash
zeus build program.zs -g -O0
gdb ./program
(gdb) break zs_fail
(gdb) run
(gdb) backtrace
(gdb) frame function pick        # one of your functions
(gdb) info locals
(gdb) print *points              # an array: where its data is, and its length
(gdb) print points->data[0]
(gdb) print *name.ptr@name.length
```

The pairs of a hash are in `h->pairs[0]`, `h->pairs[1]` and so on, and `there` is 0 in a deleted one. All of this works for a library too, from the program that loads it.

## Fix

`zeus fix` rewrites the file with the corrections marked `safe`: those that cannot change what a program does, as it did not compile before. It repeats until nothing safe is left, then reports the remaining errors. A correction that is a guess, such as a misspelt name, is only shown.

## Format

`zeus fmt` gives every program the same layout: two spaces for each block, one space around operators, one empty line at most, and one around functions and structs. It keeps your line breaks and your comments, and never changes what the program does. It prints the names of the files it changed.

With `--check` it writes nothing, and ends with status 1 when a file is not in order. That is for a continuous integration job:

```bash
zeus fmt --check native/*.zs
```

## Context

`zeus context` prints what someone, or an AI model, needs to read before changing one function: its effects, the functions that call it, the signatures it relies on, and its source. For `summary` in `examples/stats.zs`:

```context stats.zs summary
# effects: none
# called by: nothing
# calls: nothing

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

A method is named with its struct, as in `zeus context file.zs Counter.up`, and a line tells which fields it changes. The structs come with the first line of each of their methods.

The tests that call a function are among its callers, as `test "the mean of nothing"`: run those after a change, with `--filter`.

The effects are `prints`, `allocates`, `calls C`, `reads the system` (files, environment, arguments) and `changes the system` (files, input, `exit`) and `uses what the library keeps`, counted through the functions it calls. A function that receives a block also `runs its block`: what the block does counts for the function that wrote it.

## Options that change the program

By default an integer operation that overflows stops the program. `--wrap` drops that check, and the result wraps around as in two's complement. Bounds and divisions stay checked. [Performance](/docs/performance) shows what the check costs.

`--native` lets the compiler use the instructions of the machine it runs on, such as AVX2. The result may not start on another one.

## Troubleshooting

| Symptom | First check |
|---|---|
| The shell cannot find `zeus` | Run `command -v zeus` or `Get-Command zeus` in PowerShell. Check the [installation directory](/docs/getting-started#install) on your PATH. |
| Checking succeeds but building fails | Run `clang --version` in the same terminal. On [Windows](/docs/getting-started#on-windows) also check the C++ build tools. |
| A build works locally but fails on another CPU | Rebuild without `--native` and check the target architecture. |
| A host cannot load a library | Try an absolute path and check that the host and the library use the same architecture. See [host examples](/docs/integrations). |
| The browser loads JavaScript but fails to start WebAssembly | Check the request for the matching `.wasm` file in the Network tab. Deploy [both files](/docs/browser) together. |
