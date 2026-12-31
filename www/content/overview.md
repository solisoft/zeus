# Zeus

Zeus is a compiled language for the parts of a Soli application that have to be fast: loops over large arrays, parsers, codecs, numeric code. It keeps Soli's syntax, gives every value a type, and frees memory in blocks instead of with a garbage collector.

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

## Which language for what

| | Soli | Zeus |
|---|---|---|
| Runs | on a virtual machine, with typed numeric functions compiled as they load | compiled by LLVM before it runs |
| Types | optional | always known, mostly deduced |
| Memory | managed for you | arenas |
| Good at | routes, models, views, interfaces, calls to AI models | arrays, bytes, text and numbers in bulk |

They meet in a shared library: `zeus build --lib` compiles functions that a [Soli application](/docs/soli), a [Python program](/docs/python) or a [C program](/docs/c) can call. With `--wasm` the same functions run [in the browser](/docs/browser).

## What to expect

On arrays Zeus runs at about the speed of C: a prime sieve over 50 million entries takes 243 ms, against 264 ms in C. Called from Soli, it counts the words of a text about 180 times faster than Soli does. On code that is only integer arithmetic there is less to gain, because Soli compiles it too. A program of a hundred lines builds in about 80 ms, and `zeus check` finds its errors in one. [Performance](/docs/performance) has the measurements and how to repeat them. A loop can also go to [all the cores](/docs/cores), or to [the graphics card](/docs/graphics-card), in a program as in a browser.

Zeus runs on Linux, macOS and [Windows](/docs/getting-started#on-windows). The [changelog](/docs/changelog) says what each version brings, and the [specification](/docs/specification#the-promise) what will not change. [What is missing](/docs/language#not-in-the-language-yet) is listed with the language.
