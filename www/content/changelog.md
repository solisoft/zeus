# Changelog

What each version brings, the newest first.

## After 1.4.1, not released yet

- "`area` is a method of Square" names the first type of the program that has it. When several had one, the answer changed from one run to the next.
- An array or a hash that grows gives its old place back at once, from 1 MB on, instead of at the end of its `arena`. Thirty million numbers and a hash, pushed one by one, take 370 MB instead of 670.
- The [compiler in Zeus](/docs/internals#a-compiler-in-zeus) has the checker, the code generator, `build`, `test`, `fix`, `context` and the [language server](/docs/editors) too. It makes the same files as the one in Rust, to the last byte, and it compiles itself. Half a million lines take it [about as much memory](/docs/benchmarks#compiling-half-a-million-lines) as in Rust, and less time.
- In an [editor](/docs/editors), completion shows `?`, or the name of the type, for a field whose type is not known yet. It showed an empty character. The arguments of `reduce` and of a variant with a `Hash` are no longer cut in the middle.
- Very long programs compile faster. Each name was looked for in the list of all the functions: too quick to see in 20,000 lines, and most of the time of a check in 500,000. Checking [500,000 lines](/docs/benchmarks#compiling-half-a-million-lines) takes 1.3 s instead of 5.8.
- A call from [Ruby](/docs/ruby#what-a-call-costs) takes 0.14 µs instead of 2.2, with an extension that the gem compiles. A million floats take 2.5 ms instead of 21, and a string of bytes is no longer copied. On 1 KiB, where Ruby was nearly as fast, Zeus now counts bytes 13 times as fast.
- A call from [JavaScript](/docs/browser#what-a-call-costs) takes about 20 ns instead of 80, and 40 instead of 230 with a short array. The module keeps its views of the memory, and makes them again only when it grows. Build your modules again to get it.

## 1.4.1, January 1, 2027

A repair for macOS, and a faster binding for Ruby.

- On macOS, `zeus test` on a folder could stop with "cannot create … File exists", when two files were built in the same microsecond.
- The [Ruby binding](/docs/ruby#values-and-arrays) hands over large arrays faster. A million floats take 18 ms instead of 45, a million integers that change take 55 instead of 175, and a mix of floats and integers takes 39 instead of 58.

## 1.4.0, January 1, 2027

A program can start others, a function can be proved to change nothing, Ruby loads a library of Zeus, and a small library trains models.

- [`pure` functions](/docs/language#pure-functions) (`pure def` and `pure export def`) prove that a function has no external side effects and does not mutate its parameters or fields (`E0218`). `pure` is contextual and stays usable as a variable name.
- `System.status` [runs another program](/docs/texts#other-programs), and `System.warn` writes on the error output.
- The [Ruby binding](/docs/ruby) loads libraries built with `zeus build --lib`. Each exported function becomes a Ruby method. The [byte histogram](/docs/ruby#counting-bytes) compares the same work in Ruby and Zeus, including the cost of copying the data.
- A loop that adds `a[i] * b[i]` in an `Int` [checks all the numbers together](/docs/internals#what-else-a-loop-checks-once) when they are small and not negative. `dot` takes 65 ms instead of 133, where C takes 114.
- `while i < n and …` no longer checks that `i += 1` fits. The Mandelbrot of the [benchmarks](/docs/benchmarks) takes 37 ms instead of 39.
- Errors have [the colors of your terminal](/docs/command-line), and are plain in a file or a pipe.
- When `clang` is missing, Zeus says the command that installs it on your system.
- [With mise and on Arch](/docs/getting-started#with-mise-as-on-omarchy): two more ways to install Zeus.
- [Neovim with LazyVim](/docs/editors#neovim), as on Omarchy: how to add the plugin, which the page did not say, and `:checkhealth zeus` to see what is missing.

**To read and to try**

- [Train your own model](/docs/train): a library in Zeus that finds the gradients, with optimizers, a tokenizer, and trainings that go on from a file.
- [Mural](https://github.com/solisoft/zeus/tree/main/examples/mural), an application for Omarchy that paints wallpapers on the graphics card in the colors of the theme.
- [An island that rain carves](/docs/demos), in the browser.
- Search the documentation with **Ctrl K** or **Cmd K**. Try the [playground](/docs/playground), follow the [tutorial](/docs/tutorial), browse the [standard library](/docs/api) and [cookbook](/docs/cookbook), or [choose a host](/docs/integrations).
- [Native benchmarks](/docs/benchmarks) compares Zeus with C, Rust and Blood on four programs.

**Repairs**

- A large program with a function called `main` was never done compiling.
- A named argument where none is taken, `??=` on something that is not a variable, or `{ name: … }` with a name could hide behind another error that was not one, such as "this block has no `end`".

## 1.3.0, December 30, 2026

A real language model runs on the graphics card, loops on the cores take about the time of C, and JSON is read and written in the types of the program.

- [The graphics card](/docs/graphics-card) is faster: a product of two matrices of 1024 by 1024 takes 1.5 ms instead of 2.7, and 2.4 instead of 3.1 in a browser. The program gives it the next loops before it ends the ones it has, sends an array again only after a change, and `gpu for` on tables of rows and columns is one piece of work. Loops that need nothing from each other run side by side, small tables have a version of their own, and numbers of 8 and 16 bits go through the memory by whole words.
- Products of matrices of `Float16`, and of `Int8` in blocks, use [the matrix instructions](/docs/graphics-card) of the cards that have them. With them, and more of its steps side by side, [the language model](/docs/performance#a-language-model) reads a text twice as fast: 3,600 pieces a second for a text of 600, and faster than Ollama on the same card for each size measured, from 17 pieces to 3,500. It writes 95 pieces a second, against 99.
- A line can mix the card and the cores, as `best(model.scores(x))`. Only what the cores look at comes back. All the arrays used to, and [a language model](/docs/performance#a-language-model) wrote 6 words a second in place of 95.
- [`JSON.parse` and `JSON.stringify`](/docs/texts#json) read and write JSON in the types of the program, without another form between, and an error says which value is wrong: `items[0].count is 300, which does not fit in a Byte`. They are written in Zeus, and as fast as the same in C: 880 MB a second to read an array of structs, and 1.1 GB to write it.
- Loops are faster, with all their checks. A `while` that counts, a total, a `push` at each turn and an index such as `x & 1023` are [checked once](/docs/internals#what-else-a-loop-checks-once) before the first turn, and [a short `if`](/docs/internals#how-a-short-if-is-compiled) takes no jump. Over [twenty-one kernels](/docs/performance#twenty-one-kernels), the median is 1.01 times the time of C with the checks.
- `h[k] += 1` and `h[k] = h.get(k, 0) + 1` look for the key once, and a hash grows faster.
- `byteslice` is a few instructions in place of a call.
- `(x >> n | x << (32 - n)) & 0xffffffff` is one instruction, which turns a number of 32 bits. A SHA-256 takes 1.06 times the time of C.
- On Linux, a program keeps the memory of an arena for the next one. A loop that fills large arrays in an `arena` no longer waits for new pages at each round.
- [`keep`](/docs/memory#what-a-library-keeps) makes a value that stays from one call of a library to the next: a table, a file, the weights of a model.
- [`File.read_part`](/docs/texts#files-input-and-arguments) reads a part of a file. With it, the language model takes 1.2 GB of memory instead of 2.1.
- [An application](/docs/model#in-a-web-page) made with Soli, where you ask the model a question and read its answer while it is written.
- `ZEUS_CARD=time` says how long the card takes for each loop.
- A turn of `parallel for` or `gpu for` can have [several columns side by side](/docs/cores#rows): `xs[(row * n + i) * m + k]`.
- A turn can use its row [from some place on](/docs/cores#rows), `xs[i * n + from + j]`: the program checks before the loop that it stays in the row.
- [Several patterns](/docs/structs#enums) can share an arm of a `match`: `0 | 7 => "end"`.
- `x ?? throw "…"` stops with an error in place of `nil`.
- `&=`, `|=` and `^=`.

**Repairs**

- An array came back from the card after each loop when the loop was in a block, as in `best("product") do … end`.
- When the cores wrote an array in a field of a struct, all the arrays of the struct came back from the card and went there again.
- A struct of the program can have the name `T`, `K` or `V`.
- `zeus fix` writes `@name` where a method uses a field or a method of its struct without the `@`.
- `-o` with the name of a folder says so.

## 1.2.0, December 30, 2026

A loop runs on the graphics card, in a program as in a page.

- [The graphics card](/docs/graphics-card): `gpu for` gives the turns of a loop to it, through Vulkan in a program or a library, and through WebGPU in a browser. Without a card, all the cores run it. What the card cannot compute, such as a number of more than 32 bits, the cores do, so the answer is always right. The arrays stay on the card between two loops.
- [A demo](/docs/demos): a temple of marble, computed on the graphics card.

## 1.1.0, December 30, 2026

A program for the browser is faster, without a change in its source.

- [Several cores in the browser](/docs/browser#several-cores): `parallel for` shares its turns between workers, in a page that its server allows to and in Node. [The storm](/docs/demos#a-storm-on-every-core) takes 7 ms a frame in place of 50 on 8 cores, and JavaScript 61.
- In the browser, [the first call](/docs/browser#the-first-call) of a program that loops through functions takes up to half the time. `dot` takes 0.47 s instead of 0.92, and `nbody` 0.28 instead of 0.48.
- In WebAssembly and on ARM, `floor` and `ceil` are one instruction. A program for the browser that places points in a grid takes 160 ms instead of 273.

## 1.0.0, December 30, 2026

All that versions 0.3 to 0.8 bring, below, and what was repaired since. From this version on, a program [keeps its meaning](/docs/specification#the-promise). The documentation was read again from end to end, and every figure in it measured again.

**Repairs**

- A recursion without end stopped a whole Soli server in production, when the call ran on the stack that Soli gives to a request. On Linux it is now an error, which the application can catch.
- A program with thousands of levels, one inside another, stopped the compiler without an answer. It can have 5,000 of them, and has an [error](/docs/errors#e0101) past that.
- On Linux for ARM, a negative `Int8` or `Int16` given to a function of a library arrived as a positive number.
- An error on a very long line shows the part of the line around it, and only the first hundred errors are written.

**Tests**

- A twelfth kind of [random programs](/docs/internals#random-programs) calls every function with the largest numbers, `nan`, places past the end and broken texts. It found nothing wrong.

## 0.8

Released with 1.0.0. The language stops changing: this version makes sure of what is there.

**Specification**

- [A page](/docs/specification) says exactly what a program means, with the grammar and the list of all the functions, and what version 1.0 promises not to change.

**Language**

- `panic(message)` is gone: write `throw message`, which does the same and can be caught. `zeus fix` changes it everywhere.
- What follows an `end` or an `else` starts on a line of its own, and an `unless` has no `elsif`, as in Soli. They were accepted by accident.
- Constants can be declared in any order, as functions can. They can use all the operators on numbers: `&`, `^` and `>>` were missing.
- `let x: Int8 = 100 + 20` needs no `.to_i8`: the compiler computes it, as it did for floats.
- A struct cannot be called `Fn` or `Void`, which are types.

**Repairs**

- `return` alone was refused before a `,` or a `}`, as in `3 => return,`.
- A text inside a text inside a text, `"a #{"b #{"c"}"}"`, was read as one that never ends.
- What an editor showed of `to_i8`, `to_i16`, `to_i32` and of the `to_i` of a text was wrong: the first three fail when the number does not fit, and the last gives 0 for `"12abc"`.

**Tests**

- The grammar of the specification is read by a test, which compares it with the compiler on thousands of programs that it writes or damages.
- Random programs are part of the repository, eleven kinds of them, each compared with C, Soli, Python or a simpler way to run the same program. New ones run every night. [Random programs](/docs/internals#random-programs) lists them.
- The programs of every past version are kept, and must give the same answers. Of the 183 from 0.2 to 0.7, two are refused today. One changed a field of a parameter, which [is an error since 0.6](#0-6). The other called `panic`, and `zeus fix` repairs it.

## 0.7

Released with 1.0.0.

**Tools**

- `zeus lsp`, a language server for editors: errors while you write, types, definitions, uses, completion, parameters, another name for anything, layout, outline and colors. The repository has a plugin for Neovim and an extension for VS Code. [Editors](/docs/editors) shows them.
- `zeus check` reports all the syntax errors of a file at once, and no longer only the first. A missing `end` is reported at the block that lacks it, and an open quote on its line, not at the end of the file.
- Only what changed is compiled again. A program that did not change builds in 2 ms instead of 60 to 80, and one function changed in a library of 10,000 lines takes 0.37 s instead of 0.93 with 16 threads, and instead of 3.4 with 2.
- `zeus test` does not follow links to other folders, which could go round.
- A short loop has the same speed wherever it lands in the program. It could take a third longer after an unrelated change.

**Windows**

- The compiler, its programs and its libraries work on Windows, for x86-64 processors. [On Windows](/docs/getting-started#on-windows) says what it needs and what differs.
- `File.glob` finds the same names on every system. `?` and `[…]` stand for a whole character, such as `é`, and `.*` no longer finds `.` and `..`.

**Repairs**

- A function that calls itself with a larger type each time was reported after more than a second. It takes 3 ms.
- A file that ended with `struct Name` stopped the compiler.

## 0.6

Released with 1.0.0.

**Language**

- A `parallel for` can add up: `total += x`, `total *= x`, `best = [best, x].min`. The answer does not depend on the number of cores. [Totals](/docs/cores#totals) has the rules.
- `Math.sin`, `Math.exp`, `Math.atan2`, `Math.pi`, `Math.random` and the others, `x.pow(y)`, and `even?`, `zero?`, `between?`, `nan?`, `gcd`… [Mathematics](/docs/language#mathematics) lists them.
- `Int8`, `Int16`, `Int32` and `Float16` store numbers in less room. `sum` and `dot` read them directly. [Compact numbers](/docs/language#compact-numbers) has the rules.
- Vectors: `Float32x8` and `Floatx4` hold several floats, for one instruction to compute with. `xs.load(i)` and `xs.store(i, v)` go from an array to a vector and back. [Vectors](/docs/cores#vectors) shows them.
- A turn of a `parallel for` can write a row of a matrix, `c[i * n + j]`. [Rows](/docs/cores#rows) has the rule.
- [A language model](/docs/model), a small one, that learns and writes in 670 lines of Zeus.
- `Float32.from_bytes(bytes)` and `xs.to_bytes` read and write numbers as a file has them, for all the types of numbers.
- A function cannot change a field of its parameter any more: it changed a copy, and the change was lost. Write a method, or change a variable: `copy = p`.
- `let x: Float32 = 1.0 / 3.0` needs no `.to_f32`: the compiler computes it.

**Speed**

- A page, Python or Soli gets back fewer arrays from a call: the compiler follows which ones a function can give as its result.
- The threads of a `parallel for` stay for the next one, also between two calls of a library. A loop of 8 turns of 2.6 µs takes 4 µs instead of 110.
- `Math.exp`, `Math.log` and `Math.tanh` are 3 to 5 times faster on `Float32`, up to 15 times with `--native`. They also take a `Float32x8`.
- `min` and `max` are 9 times as fast on a `Float[]` or an `Int[]`, and 15 on a `Float32[]`.
- `xs.slice(a, b).sum`, and the same with `dot`, `min` and `max`, copy nothing. A `dot` of two slices of 256 numbers is 15 times as fast.
- `round`, `floor` and `ceil` are up to 3 times as fast on a processor without a special instruction, which is what a program is built for without `--native`.

## 0.5

Released with 1.0.0.

**Language**

- `try`, `catch`, `finally`, `throw` and `x = f() rescue 0`, written as in Soli. A program goes on after an error, even an index out of bounds or a recursion without end. [Errors](/docs/tests#errors) shows them.
- The functions of texts, with the names and the answers of Soli: `split`, `lines`, `chars`, `substring`, `trim`, `index_of`, `count`, `includes?`, `starts_with?`, `ends_with?`, `replace`, `upcase`, `downcase`, `capitalize`, `lpad`, `rpad`, `reverse`, `to_i`, `to_f`, `ord` and others, `text * 3`, and `for c in text`. [Strings](/docs/texts#cutting-and-searching) has them all.
- `int(text)` and `float(text)` read a number or fail.
- `struct Stack<T>` and `enum Result<T>`, with methods, for any type. [Structs and enums for any type](/docs/structs#structs-and-enums-for-any-type) shows them.
- Tests: `test("…") do`, `describe` and eleven assertions such as `assert_eq` and `assert_raises`, written as in Soli. [Tests](/docs/tests#tests) shows them.
- `print`, `"#{x}"` and `==` work on arrays, hashes, structs and enums, and `x.inspect` shows the quotes. [Print and compare](/docs/language#print-and-compare) shows them.
- Files, the input, the arguments and the environment, with the names of Soli: `File.read`, `File.lines`, `File.write`, `File.append`, `File.exists`, `File.glob` and others, `mkdir_p`, `input`, `System.argv`, `getenv`, `hasenv`. `exit(code)` ends a program. [Files, input and arguments](/docs/texts#files-input-and-arguments) shows them.
- `"\u{e9}"` is the character with this number.
- For arrays: `first`, `last`, `min`, `max`, `includes?`, `index_of`, `count`, `take`, `drop`, `slice`, `reverse`, `join`, `empty?`, `clear` and `xs + ys`. For numbers: `clamp`, `round(2)`, `chr` and `to_s(16)`.

**Tools**

- `zeus test` runs the tests of a file or of a folder, each in its own process, on all the cores. [Test](/docs/command-line#test) shows it.
- `zeus run file.zs a b` gives `a` and `b` to the program.
- `zeus context` names the tests that call a function.

**Speed**

- Cutting a text makes parts of it without a copy: `split` on 15 MB takes 4 ms, where Rust takes 25, Soli 48 and Python 70.
- `==` on two short texts takes 1 ns instead of 8.
- An executable only has the parts of the runtime that it uses: 21 KB for a program that prints a line, instead of 50.

**Repairs**

- Messages wrote `Hash<String,?Int>` for `Hash<String, Int>`.
- In a function for any type, a line such as `x.up`, where `x` is a `T`, was refused.

**To know when you upgrade**

- `int`, `float`, `exit`, `input`, `getenv`, `hasenv`, `mkdir_p` and those that start with `assert_` are functions of the language, so a program cannot have its own.
- `try`, `catch`, `finally`, `rescue` and `throw` are reserved words.
- An error that nothing catches shows its whole text. It used to stop at 400 bytes.

## 0.4

Released with 1.0.0.

**Language**

- `enum` and `match`, written as in Soli. A variant can hold values, an enum can have methods, and the compiler refuses a `match` that forgets a case. [Enums](/docs/structs#enums) shows them.
- `case … when`, with several values or ranges in a `when`. An `if`, a `case` or a `match` can give a value: `x = if …`.
- `==` compares two structs, field by field.
- A function can fill an array of strings, or of structs that hold strings, that it is given. It used to be refused, except with `push_copy`. The calls are checked instead: [Memory](/docs/memory#an-array-cannot-hold-something-that-dies-before-it) explains it.
- Methods in structs: `def area -> Float` inside a `struct`, with `@x` for a field and `p.area` to call it. A method that assigns `@x` changes the value in place. [Methods](/docs/structs#methods) has the rules.

**WebAssembly**

- `zeus build file.zs --wasm` makes a module for the browser and for Node, with the JavaScript that loads it. A failure is an exception with its line. [Calling Zeus from JavaScript](/docs/browser) shows how, with the time of six programs in Zeus and in JavaScript.
- [Three demos](/docs/demos) of it: a neural network that learns a picture in front of you, grains of marble, and water.

**From Soli**

- `Floats.new(n)` in Soli makes an array of numbers that a function in Zeus reads and writes without a copy: 1.3 ms instead of 13 to change five million of them. [Floats](/docs/soli#floats) shows it. Soli has it since version 3.12.

**Speed**

- Turning a `Float` into text takes 0.05 microseconds instead of 3.6, for a number with all its digits.
- A loop over a grid checks its indexes once, before it starts, as a loop over `xs[i]` already did. One step of [these waves](/docs/browser), on 787,000 points, takes 0.27 ms instead of 1.1. [How an index is checked](/docs/internals#how-an-index-is-checked) tells which loops can.
- `dot`, a sum of products of whole numbers, takes 143 ms instead of 185, because LLVM now knows the bounds of a loop.

**Tools**

- `zeus context file.zs Circle.area` works on a method, and tells which fields it changes.
- `zeus fmt` keeps `-x` in one piece at the start of a line.

**To know when you upgrade**

- `self`, `enum`, `match`, `case` and `when` are reserved words. They can still name a field or a method.

## 0.3

Released with 1.0.0.

**Language**

- Blocks on arrays, written as in Soli: `map`, `filter`, `reduce`, `sort`, `sort_by`, `any?`, `all?` and `each_with_index`. They run as fast as the loop written by hand. [Blocks](/docs/arrays#blocks) has the list.
- Your own functions can receive a block, with a parameter such as `ok: Fn(Int) -> Bool`.
- Functions for any type: `def largest<T>(xs: T[]) -> T`, compiled once for each type that a call needs. [Functions for any type](/docs/structs#functions-for-any-type) explains it.
- The name of a function can end with `?`.
- Values that can be absent: `Int?`, `String?` or any type followed by `?`, with `nil`, `x ?? other` and `x ??= other`, written as in Soli. The compiler refuses to use one before a test, so `nil` never stops a program. [Values that can be absent](/docs/tests#values-that-can-be-absent) shows the tests that it follows.
- `h.get(k)` gives `nil` when a key is missing, and `xs.find { |x| … }` when no element fits.
- `parallel for i in 0...n` runs the turns of a loop on all the cores, with the result of the same loop on one. The compiler refuses a turn that could disturb another. [Several cores](/docs/cores) has the rules.

**Libraries**

- An `export def` can return an array of numbers or of `Bool`: Soli receives an array, Python an `array.array`, and C an address and a length. [From Soli](/docs/soli#what-crosses), [from Python](/docs/python#what-crosses), [from C](/docs/c#the-header)

**Speed**

- A simple loop checks its indexes once, before it starts, which lets the compiler use vectors. `ys[i] = xs[i] * 1.5 + 1.0` over 20,000 floats takes 2.2 µs instead of 8.8. With `Float32`, it is 1.2 instead of 8.6.
- Large arrays fill about three times faster on Linux: adding five million integers one by one takes 18 ms instead of 67. Zeus asks the system for large pages of memory.
- A long table written in a program compiles at once. An array of 900 texts used to keep the compiler busy for more than 25 s, and now takes 70 ms.

**To know when you upgrade**

- `xs.each` visits the elements that are there when it starts, as in Soli. It used to visit the ones that its block added too. `for x in xs` still does.

## 0.2.0, December 29, 2026

Hashes, programs of several files, macOS, and binaries to [download](/docs/getting-started#install).

**Language**

- Hashes: `Hash<String, Int>`, with `get`, `has_key`, `delete`, `keys`, `values` and `each do |key, value|`, written as in Soli. A missing key stops the program with its name. [Hashes](/docs/arrays#hashes) has the details.
- `xs.each do |x|` on arrays.
- Programs of several files, with `import "./shapes.zs"`. [Several files](/docs/language#several-files) says who sees what.
- `Float32` and `Float32[]`: half the memory of a `Float`, and twice as many numbers computed at once. They cross to C and to Python.
- `xs.sum` adds an array of numbers, and `a.dot(b)` the products of two. 100,000 products of 4,000 floats take 44 ms instead of 263 with a loop, and 17 ms with `Float32`. Every machine gives the same digits.
- A function that calls itself without end stops with `too many nested calls` and the line. It used to crash the program, or the server that had loaded the library.

**Tools**

- Zeus runs on macOS too, on Apple processors. Every change is tested there, and on Linux with x86 and ARM processors.
- `zeus fmt` gives programs one layout, and `zeus fmt --check` tells whether they have it. [Format](/docs/command-line#format)
- `-g` keeps the lines and the variables for gdb, lldb and perf, and `-O0` turns the optimiser off. [Debug and profile](/docs/command-line#debug-and-profile) shows how to use them.

**Speed**

- Builds are two to six times faster: 62 ms instead of 135 for `fib`, and under a second instead of 6 for a library of 10,000 lines. The runtime is compiled once and kept, and a long program is cut into parts compiled at the same time.
- Small recursive functions are up to twice as fast: `fib(38)` takes 76 ms instead of 157.

**To know when you upgrade**

- The first build after an installation takes about 0.25 s, the time to compile the runtime. It is kept in `~/.cache/zeus`, a folder you can delete at any time.

## 0.1.0, December 28, 2026

The first version, on Linux.

- The language: Soli's syntax, with types that are always known and mostly deduced. Structs are values, and there are arrays, strings, constants and calls to C. [Language](/docs/language) has it all.
- Memory freed in blocks with `arena`, and a compiler that refuses a value used after its arena. [Memory](/docs/memory) explains how.
- Checks for array bounds, integer overflow and division by zero, with the line in the message. `--wrap` turns the overflow check off.
- `zeus build --lib` makes a shared library, with its C header and a manifest. It can be called [from Soli](/docs/soli), [from Python](/docs/python) and [from C](/docs/c).
- Tools for editors and AI agents: `zeus check --json` reports errors as data, `zeus fix` applies the safe corrections, and `zeus context` prints what is needed to change one function.
