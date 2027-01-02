# Inside the compiler

The compiler is written in Rust and the runtime in C. `zeus check` takes the program through type and lifetime checking. A native build continues through LLVM IR generation and linking with Clang.

| Step | File | Does |
|---|---|---|
| Sources | `src/source.rs` | reads the file and what it imports, one after the other in one text |
| Lexer | `src/lexer.rs` | text to tokens |
| Parser | `src/parser.rs` | tokens to the tree in `src/ast.rs`; goes on after a mistake, to report the others |
| Checker | `src/check.rs` | names, types and lifetimes; gives the typed tree in `src/ir.rs` |
| Generator | `src/codegen.rs` | typed tree to LLVM IR, as text |
| Build | `src/build.rs` | runs `clang -O2` on the IR and links it with the C of `src/runtime`; writes the header and the manifest |

`src/fmt.rs` lays out programs from their tokens, `src/debug.rs` describes the lines, the variables and the types for a debugger, `src/natives.rs` lists the functions of the runtime that a method calls, `src/context.rs` answers `zeus context`, `src/lsp.rs` talks to [editors](/docs/editors) and `src/editor.rs` has the answers, `src/writes.rs` finds the arrays that a function may change, and `src/diag.rs` prints errors as text and as JSON.

`--emit-ir` shows what the generator produced:

```bash
zeus build file.zs --emit-ir | less
```

## What is written in Zeus

Some of the language is made in Zeus, in files that come with the compiler. `src/prelude.zs` compares and shows arrays and hashes, and `src/json.zs` reads and writes JSON. A program contains only the functions that it calls, in a version for its types, and LLVM compiles them with the rest of it. A function of the runtime in C is always a call.

[JSON](/docs/texts#json) was first written in C, then again in Zeus. Both read an array of 200,000 structs at the same speed, and Zeus writes it 30% faster. These files can use five operations that a program cannot: the place in the program that asks for a value, an error at that place, how many of 16 bytes need no care in a JSON text, the bytes of a text added to an array, and an array seen as a text. `src/check/json.rs` writes the part that depends on the fields of a type. A struct first compares each key with the one that should come next, in one go, and searches only when it is another.

### A compiler in Zeus

`compiler` has the compiler again, in 38,000 lines of Zeus: `run`, `build` with its programs, libraries, WebAssembly modules and loops for the graphics card, `test`, `check`, `fix`, `fmt`, `context` and `lsp`. The `zeus` that you install does not use them. They are a large program to write in the language, and they show what it lacks: `System.status` and `System.warn` come from there.

It can compile itself. `ZEUS_OWN` tells it where the runtime and the prelude are:

```bash
zeus build compiler/main.zs -o zeus-in-zeus
export ZEUS_OWN=$PWD/src
./zeus-in-zeus build compiler/main.zs -o again
cmp zeus-in-zeus again
```

The two files are the same, to the last byte. It starts clang and the tests through `sh`, so it builds on Linux and macOS only.

Here is the time that each of the two takes for these 38,000 lines, and its memory:

| | In Zeus | In Rust |
|---|---|---|
| Check them | 96 ms, 149 MB | 235 ms, 74 MB |
| Check them and write their 418,000 lines of IR | 217 ms, 194 MB | 364 ms, 103 MB |
| Answer an editor after a change in them | 109 ms, 179 MB | 228 ms, 88 MB |

The one in Zeus writes each function in an [arena](/docs/memory), which gives back its drafts at once. What it knows of the program stays until the end, and takes twice as much as in Rust here. For [half a million lines](/docs/benchmarks#compiling-half-a-million-lines), both need about the same.

`src/itself.rs` builds them and compares them with the Rust: the same tree, the same types or the same errors, and the same IR to the last character, for each program of the repository and for thousands of altered copies. It compares what both language servers answer in some places of each program, and of copies that someone is still writing. It also compares the finished executables, libraries and modules of thirteen programs, one of which is the compiler. `tests/suite.rs` compares what the commands print.

## Why a build is quick

Almost all the time of a build goes into clang, so Zeus gives it less to do and more processors to do it on:

- A program of more than 5,000 lines of IR, about 500 lines of source, is cut into units that are compiled at the same time. A unit carries a copy of the small functions it calls from another one, so LLVM can still inline them. The cut depends on the program only, and every machine produces the same file.
- What clang makes is kept: the runtime, each unit, and the program itself. Its name in `~/.cache/zeus`, or in `$XDG_CACHE_HOME/zeus`, is a number of 128 bits made of all it depends on: the text given to clang, the options, the version of clang. So there is nothing to compare and nothing to clean by hand: the same text has the same name. What no build used for a week goes away, and the folder can be deleted at any time.
- A change in one function has to leave the text of the other units as it was. So a unit ends at a function chosen by its name and size, not by what comes before; it only has the structs that it uses; and an error says "line 3 of this function", with a small table apart that tells where each function starts.

## How an editor gets its answers

`zeus lsp` runs the same steps up to the checker, at each change. While it checks, the checker writes down what each name stands for, and an answer is a search in this list.

A file that is being written is broken most of the time. The lexer ends a quote or a bracket that stays open where the layout says it should, the parser leaves out a line that it cannot read, and closes a block at the first line that is not deeper than its start. So the rest of the file keeps its meaning. To know what can come next, the server puts a name of its own at the cursor, and looks at what the checker expects there.

To give another name, it writes the new program in memory, checks it, and compares: each use of the old name must be a use of the new one, and there must be no other.

## How WebAssembly is made

`--wasm` uses the same IR: addresses are 32 bits instead of 64, and every size in it is written as a question for LLVM. clang compiles the program and a runtime of its own, `src/runtime/wasm.c`, into one object, and keeps only the functions that are used.

An object is nearly a module already. `src/wasm.rs` moves its addresses to leave room for the stack, gives it a memory, and names what it exports. So there is no linker to install.

A program with a [parallel loop](/docs/browser#several-cores) has atomic instructions, and a memory that JavaScript gives it. The same file works with a shared memory and with an ordinary one: one byte tells which, and JavaScript sets it. A worker is another instance of the module on the same memory, with a stack of its own and its own copy of the few variables that each thread has. The stack of the first thread is at the start of the memory, where an engine stops what goes too far. That of a worker is not, so there a function that calls itself looks at how much is left, as it does on a system.

A failure calls a function of JavaScript that throws, and the exception goes through the running functions. What was allocated is in arenas, and `zs_close` closes them.

## How blocks are compiled

The block of `map`, `filter` and the other methods is copied into the loop that the method stands for, before LLVM sees it.

A block given to a function of the program becomes a function of its own. The caller passes two addresses: that function, and a list with the arena and the variables that the block uses. The function that receives the block is inlined where it is called, and so is the block, which leaves the loop you would have written. Two cases keep the calls: a function that calls itself, and `-g`.

`sort` turns each element into a 64-bit number that sorts like it, and orders these numbers one byte at a time. Texts go by groups of 8 bytes, and only as far as needed to tell them apart.

## How functions for any type are compiled

The body of a function with a `<T>` is checked once with a type that agrees with everything. That finds what is wrong for every type, even if nothing calls the function. Each call then decides the types, and the function is checked and compiled again for them, once for each different list of types. What fails there is reported at the call, as `E0213`.

## How parallel loops are compiled

The body becomes a function that runs the turns from one number to another. It receives an arena and a copy of the variables it uses, and nothing in it is shared but the arrays.

The runtime cuts the loop into 32 parts for each thread, and each thread takes the next part when it is free, so a few long turns do not make the others wait. The threads stay for the next loop. They look out for it during 50 µs, which starts it at once, and then sleep. When two threads of a server call the library at the same time, the second loop has threads of its own. Those that stay end before the library is unloaded, and the child of a `fork` starts others. In a browser the same code, `src/runtime/team.c`, shares the turns between workers. The thread that shows a page may not sleep, so it watches the others end. When a loop has 1,024 turns or more, the time of the first thousandth tells whether the threads are worth it.

An error stops the parts after its own, and lets the ones before end: one of them may fail too, and its error is the one that a loop on one core would give.

Finding what a turn may write is the work of the analysis that already tells Python, Ruby and C which arrays a function changes. The test suite was also run with ThreadSanitizer, which found no race.

## How loops for the graphics card are compiled

A [`gpu for`](/docs/graphics-card) is compiled twice. Once as a `parallel for`, for the cores. And once from the same tree, in `src/card.rs`, to WGSL, the language of the cards in a browser. The functions that a turn calls go along, one copy for each array that they receive. For a program, `src/spirv.rs` reads this WGSL and writes SPIR-V, the instructions that Vulkan takes, so there is one translation to keep right and nothing to install.

A card has no errors: a number that is too large turns around, and an index out of bounds reads something else. So the code that Zeus writes checks both, and raises a flag. After the loop, the runtime reads the flag. When it is up, it forgets what the card did, and the cores run the loop from its start with whole `Int`s. They give the right number, or the error with its place. These checks cost little where they are made once, at the two ends of a loop, as [for the cores](#how-an-index-is-checked).

Many loops need no flag. All they have to check is at the ends of loops whose number of turns is known before the first one, and `src/card.rs` then gives these checks to the cores. The turns of such a loop cannot fail, so the next loop leaves without waiting for it. They go to the card in lists of 32 at most, up to 80 ms of work ahead: the card has the next list before it ends one, and a list leaves early when the card has nothing else to do. That takes a time that can be foretold. `src/even.rs` leaves out the loops whose turns are longer or shorter with what is in the arrays. The clock of the card times the others now and then, and the runtime waits for a loop again, to measure it, when one of its numbers has more than doubled. It keeps up to eight times for each loop, as one that computes a small table, then a large one, comes back to both.

A list of loops says which one needs another. `src/runtime/vulkan.c` keeps, for each array, the last loop that wrote it and the last one that read it. A loop that uses nothing of those before it starts beside them, and the card is at work on both.

The memory of a card gives 64 or 128 bytes at a time, and thousands of turns read it together. When each takes four numbers of its own row, the rest of what the memory gave is often gone before the next four are asked for. So `src/card.rs` writes the turns of a short inner loop 16 at a time, then four, then one, which the drivers turn into large reads: a sum over the rows of a table of 256 MB went from 62 ms to 7.7. Such a loop takes numbers of 16 bits by two, as a word of the card has two of them, after a look at where the row starts. And a loop that fills whole words with numbers of 8 bits writes four at once: one by one, each write has to spare the three others. The parts of an index that an inner loop does not change are computed before it, by `src/around.rs`.

A table in `src/runtime/card.c` knows which arrays are on the card, and which side has the latest numbers. The compiler finds the functions whose arrays come to such a loop, and adds a question before the lines that use these arrays: nothing happens when the card has nothing new. The question says whether the lines write, in `src/held.rs`: an array that the cores only read is still good on the card. It follows the fields of a struct one by one, and takes an array of arrays as a whole. A line can have both sides, as `best(model.scores(x))` when `scores` has such a loop and `best` does not. The program then asks after the call for what the rest of the line uses, and all else stays on the card. A program without `gpu for` has none of this.

`src/runtime/vulkan.c` finds the library of Vulkan when the program runs, so the same executable works on a computer without one. A thread opens the card while the program starts. A system takes a card that does not answer for a broken one, and resets it with the screen: so a long loop goes there in parts of 40 ms at most. Where the card shares the memory of the processor, the arrays are where both can read them. Elsewhere they are copied to the memory of the card, and `ZEUS_CARD=apart` does so anywhere, for the tests.

WebGPU gives its answers between two tasks of a page, and a function that waits for one never ends its own. So a worker talks to the card, and the page watches a number in the memory that they share. A browser looks at the card every 2 ms, unless somebody asks it something: the worker asks for nothing again and again, and the answer comes in 0.2 ms.

When a turn is a loop itself, `src/tiles.rs` looks if its turns need each other. If each has its own elements, the card runs a turn for each pair of row and column. When the pairs read the same elements, as in a product of matrices, one turn of the card takes 4 rows by 4 columns and reads each element once, which is three times as fast. With a third loop around, the tables go to the card in one piece, one below the other. The tiles have a price, which a small table does not repay: below 1,024 of them, another version of the loop runs, without tiles. The program has both, and `src/runtime/card.c` chooses at each call. Three loops whose turns share nothing run side by side as well when each turn has a loop of its own: a card waits long for each element, so it needs many turns that wait together.

`src/grids.rs` recognises a sum that is one element of a product of matrices, of `Float16`, or of `Int8` in blocks with scales. A third version of the loop then uses the cooperative matrices of Vulkan, for the cards that multiply 16 rows by 16 columns at once. 32 turns make a group, which has 32 rows and 32 columns. The numbers go from the memory to the registers of the card as they are, those of four blocks ahead, because the memory is slow to answer and these requests wait together. When [a language model](/docs/performance#a-language-model) reads 600 pieces of text, its products of 8 bits take 96 ms with them and 146 without, and those of 16 bits 16 ms and 74. Where the tiles do not fall right, the last one begins before its place, and writes only what the others have not. `ZEUS_CARD=tiles` leaves these instructions aside, to compare.

## How an index is checked

An index is compared with the length of the array, and a wrong one stops the program with its line. A short loop does it once for all its turns:

```zeus
def smooth(xs: Float[], out: Float[], width: Int, y: Int)
  for x in 1...width - 1
    at = y * width + x
    out[at] = (xs[at - 1] + xs[at] + xs[at + 1]) / 3.0
  end
end
```

Each index here goes up by one at each turn, so it is right everywhere if it is at the first turn and at the last one. Zeus computes these two before the loop, for `at - 1`, `at` and `at + 1`. When they fit, a copy of the loop without any check runs, and LLVM can use vectors. When they do not, the other copy runs, and stops at the right turn.

It works for sums, differences and products of whole numbers that move by the same step, in a `for`, and in a `while` that counts up or down to a limit: `while i + 3 <= xs.length`, with `i += 3` in it. An index can also be right because of how it is made. In `count[byte] += 1` it is 255 at most, and in `table[x & 1023]` it is 1023, so one look at the length of the array is enough.

A loop checks each index when it takes elements out of an array, holds another loop, or computes the index in another way.

## What else a loop checks once

The same two copies of a loop serve for its numbers and for the arrays that it fills. This is in `src/codegen/turns.rs`:

- **Totals.** In `n += xs[i] % 10`, a turn adds 9 at most, and the number of turns is known. So the loop looks once if `n` has room for all of them.
- **Numbers with a bound.** `src/codegen/bounds.rs` finds the largest value of an expression from its operations: `(x * 31 + b) % 1000` always fits when `x` was less than 1000 before the loop, because each turn makes it so again.
- **Pushes.** A loop that pushes at each turn asks for the room of all its elements before the first one. Then a `push` is a write and an addition. The loop first makes sure that two names are not those of the same array.

For a native loop that only adds `a[i] * b[i]` to an `Int` starting at zero, `zs_small_dot` can check the operands while computing the sum. It combines their bits with OR. If the result is below 2²¹, every operand is nonnegative and below 2²¹. With at most 2²¹ products, even the largest partial sum is below 2⁶³. Otherwise Zeus discards the result and runs the checked loop.

A strict comparison can prove a step safe even in a loop with another exit condition. In `while i < limit and x * x <= 4.0`, the single update `i += 1` fits because `i` is strictly below the largest integer when the body starts.

None of this can change what a program does. A loop that hopes too much runs its careful copy, which stops at the right turn with the right line. The `turns` programs below are written to go wrong exactly there.

## How a short `if` is compiled

A processor guesses which way a jump goes, and a wrong guess costs it 15 to 20 cycles. LLVM computes both sides of a short `if` and keeps one, but not when a side may stop the program, as an addition or an index can. `src/codegen/choice.rs` does it when it knows more:

- `n += x if c` always adds something, `x` or 0, with one check.
- When one side of the `if` gives `x / 2` to `x` and the other one `3 * x + 1`, both are computed after one look at `x`: when it is not huge, both fit.
- `a[i] = t if t < a[i]` always writes the element. LLVM does not, because another thread could write it in between. In Zeus none can: a [parallel loop](/docs/cores) is refused when a turn may write what another one uses.
- `c == 3 or (c == 2 and a[at] == 1)` reads `a[at]` even when `c` is 3, if the loop knows that the index is right.
- `(x >> 7 | x << 25) & 0xffffffff` takes one jump that always goes the same way: a number of 32 bits turns in one instruction, and any other one is computed as it is written.

The condition lets LLVM use vectors for the game of life, which takes a third of the time of the same loop in C.

With a check for each number of both sides, a jump that is easy to guess would be faster, so other `if` keep it.

## How methods are compiled

A method is a function that takes the fields as its last argument. One that assigns `@x` also returns the fields it may have changed, itself or through the methods it calls, and the call writes them back where the value was.

A pointer to the value would cost the same, and would be dangerous: a method can add to the array that holds its value, which moves the array. Returning only the changed fields matters for lifetimes too. A method that changes a number can run inside an `arena` on a value from outside, even when this value also holds strings.

## How absent values are compiled

A `T?` is a struct of a byte, which says whether the value is there, and the value. No memory is allocated for it.

The checker keeps the set of variables that hold a value at each line. A condition adds some to each side of an `if`, and what is known on both sides stays known after it. The code of a loop, or of a block, starts without the variables that it assigns, because it may run again. 4,300 programs written at random, with tests, loops, blocks and assignments mixed, gave the same output in Soli, where using `nil` is an error.

## How enums are compiled

An enum is a struct: a byte with the number of the variant, then slots for the values. Two variants share a slot when it has the same type in both. So a slot is only ever read as what was written in it, at the cost of a little memory for enums whose variants hold many types.

A `match` becomes an `if` with its `elsif`, which LLVM turns into a jump table. The last arm has no test, since the checker has proved that the arms cover every value. It does it by looking for a value that no arm takes, and an error shows the ones it finds. An arm that adds nothing to those above it is found in the same way.

## How lifetimes are checked

Each value has a `Region`: two arena depths, where 0 is the program itself, 1 the caller's arena, and 2 and up the `arena` blocks around the code.

- `hi` is the shortest-lived memory the value may reach. A value can only go somewhere that ends no later: that is `E0301`.
- `lo` is the longest-lived array able to hold references that the value may reach. A reference can be stored through it only if it lives at least that long: that is `E0302`. Parameters have a `lo` of 0, as only the caller knows.

A function that stores a value in one of its parameters is not refused. It is marked, and so are the functions that hand it their own parameters. When every function has been read, a call to a marked one is an error if what it is given can reach an array older than the arena of the call. To check this, programs full of arenas are written at random, their refused lines are removed, and the rest runs with AddressSanitizer: it must read no freed memory, and print what it prints when arenas free nothing. With the check taken out of the compiler, one program in four fails.

A variable keeps the bounds of everything assigned to it. A call is assumed to return something that any of its arguments may reach, or that its block gives. A function may give a block only what lives as long as the function's own caller, since the block may keep it. Nothing is annotated in the source, and the price is that some correct programs are refused.

## Memory at run time

An arena is a list of blocks, the first of 64 KB and each next one twice as large, up to 8 MB. Allocating moves a pointer. One block is kept for each thread, so an arena in a loop does not call `malloc`.

What a library [keeps](/docs/memory#what-a-library-keeps) is in an arena of its own for each `keep`, which ends with the program, and in a global variable. The check gives it a `lo` and a `hi` of 0, above the arena of any call. A function that uses it first asks `src/runtime/keep.c` if it is made. What comes from the host takes a lock before, and a loop on the card marks these arrays, so that they stay there when the call ends. Before a `fork`, the process waits for the call that runs and brings them back, because a card does not follow into the copy.

An array is a header (address, length, capacity, arena) and its data. When it is the last thing allocated, it grows where it is; otherwise its data moves. From 1 MB on, it has a block of memory for itself, and gives it back when it moves. A string is an address and a length, which is why `split`, `trim` and `byteslice` copy nothing.

A hash keeps its pairs in one block, in the order they were added, and a separate index that finds them. The hash function starts from a number drawn when the program starts, so nobody can prepare keys that all fall in the same place.

## Failures

A failed check calls a function that prints the message and exits. In a library, each exported function first sets a return point with `setjmp`. A failure closes the arenas opened since, then jumps back, and the call returns 1.

A `try` does the same. Its body becomes a function, like a block, which the runtime calls after it has set a return point. The function around gives it the values that it only reads, and the address of the variables that it changes: these are always in memory, so what they held at the time of the error is not lost. A `return` or a `break` in the body cannot leave the function around by itself. The body answers with a number, and the code after the `try` does what it says.

In WebAssembly there is no `setjmp`, so the runtime asks JavaScript to call the body in a `try` of its own. This is why it costs more there.

## Tests

```bash
cargo test --release
cargo fmt -- --check
cargo clippy --all-targets -- -D warnings
```

The tests run the compiler on programs: the ones in `tests/bad` must be refused with a given error on a given line, the ones in `tests/fail` must stop with a given message, and the ones in `tests/soli` must print the same in Soli. A C program calls a library and checks that failed calls leave no memory behind, and another makes each allocation fail in turn.

With Ruby, Fiddle, JSON and Minitest available, `cargo test --release --test suite is_called_from_ruby` builds six libraries and runs `ruby/test_zeus.rb`. It checks scalar and array values, shared arguments and writes that survive a failed call.

`tests/past` has the programs that each version ran, as they were then. They must compile and print the same today, and so must the Python and C hosts of these versions with libraries built by this compiler. If a change of the language refuses one of them, `tests/past/changed.txt` has to say so.

The [specification](/docs/specification) is tested too. `tests/spec/grammar.py` reads the grammar in the page and compares it with the compiler in both directions: it recognises the programs of the repository, writes others that the compiler must accept, and damages some, which both must refuse alike. Another test compares the list of names with that of the compiler, which editors show.

The Zeus examples on this site are compiled and run by the same tests, and their output compared. A code block goes in `www/content` as Markdown:

- `zeus` has to compile, and with `run` after it, to print the `output` block that follows;
- `zeus E0302` has to be refused with that code, and the `error` block that follows is the exact message.

### Random programs

Tests written by hand only find what their author thinks of. `tests/random` writes programs at random, and compares each with something that is not this compiler:

| Kind | Programs of | Compared with |
| --- | --- | --- |
| `programs` | functions, loops, arrays, blocks | the same in C, and in Soli |
| `texts` | what texts, numbers and arrays can do | Soli |
| `nil` | variables that may be `nil`, tested in every way | Soli |
| `errors` | `try`, `catch`, `finally`, `rescue` | Python |
| `shown` | values of any type, printed and compared | Python |
| `parsed` | JSON texts, right or damaged, read in types made at random | Python, also for the place of an error |
| `small` | compact numbers and vectors | Python |
| `indexes` | indexes near the ends of arrays | the program that checks them all |
| `turns` | loops with totals, pushes and short `if`, near the largest numbers | the program that checks them all |
| `extreme` | every function, with the values where a mistake would hide: the largest numbers, `nan`, places past the end | the program without optimisation, and the one with AddressSanitizer |
| `generic` | structs for any type | a struct written for each type |
| `cores` | parallel loops | one core, and the exact places that each turn touches |
| `card` | loops for the graphics card, and what the cores do between them | the cores |
| `grids` | products of matrices for the graphics card, and tables of rows | the cores |
| `page` | the same programs, on the card of a browser | the cores |
| `arenas` | arenas in loops, blocks and calls | the program that gives nothing back, both with AddressSanitizer |
| `damaged` | files with a piece missing or added | nothing: the compiler must answer |

```bash
python3 tests/random/run.py --seconds 60        # every kind
python3 tests/random/run.py cores --seed 41     # one program, again
python3 tests/random/watched.py                 # the tests, with sanitizers
```

`cargo test` runs a few programs of each kind, always the same ones, and a workflow runs new ones for ten minutes a kind every night. Each kind was tried on a compiler broken on purpose, with one line changed where it matters: it has to notice.

A sanitizer sees a block of an arena as one piece of memory. So under AddressSanitizer the runtime leaves a gap after each thing that it allocates, and uses no block twice.
