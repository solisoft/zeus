# Zeus

Zeus compiles your loops to native code or WebAssembly. Call them from Ruby, Python, Soli, JavaScript or C. The compiler checks types and memory lifetimes. No garbage collector.

```zeus run
def longest(line: String) -> String
  best = ""
  for word in line.split(" ")
    best = word if word.length > best.length
  end
  best
end

let found: String[] = []
for line in ["a sky full of thunder", "bolt after bolt"]
  arena
    found.push_copy(longest(line))
  end
end
print(found.join(", "))
```

```output
thunder, after
```

The shaded lines run in an `arena`: everything they allocate, the array that `split` makes included, is freed in one step at the `end`. The compiler refuses a program that would use such a value afterwards, so `push_copy` copies the word to where `found` lives. [Memory](/docs/memory) explains the rule.

## Start here

- [Try the playground](/docs/playground) to run Zeus in this browser.
- [Build a small CSV analyzer](/docs/tutorial) to learn the language in 15 minutes.
- [Choose an integration](/docs/integrations) to move a slow loop out of an existing application.
- [Find a function](/docs/api) or [solve a common task](/docs/cookbook).

## What gets faster?

| Workload | Original | With Zeus |
|---|---:|---:|
| [Count bytes in 8 MiB from Ruby with YJIT](/docs/performance#calling-from-ruby) | 208.41 ms | 2.75 ms |
| [Count words in 2.6 MB from Soli](/docs/performance#against-soli) | 256 ms | 1.4 ms |
| [Repeat an integer dot product 100,000 times](/docs/benchmarks) | 114.36 ms in C | 64.76 ms |

The timings include the cost of passing data from Ruby and Soli. For 1 KiB the Ruby loop finishes first. Each row links to its own inputs and measurement method. The dot product uses the development compiler after 1.3.0.

## How Zeus works

Zeus shares [Soli’s syntax](/docs/language#differences-from-soli). Every value has a type before a program runs. LLVM generates machine code. A loop runs on one core unless you ask for [parallel execution](/docs/cores) or the [GPU](/docs/graphics-card).

Zeus runs on Linux, macOS and [Windows](/docs/getting-started#on-windows). See the [language guide](/docs/language), [current limitations](/docs/language#not-in-the-language-yet), [compatibility promise](/docs/specification#the-promise) and [release history](/docs/changelog).
