# Zeus

Zeus is a compiled language for the parts of a Soli application that have to be fast: loops over large arrays, parsers, codecs, numeric code. It keeps Soli's syntax, gives every value a type, and frees memory in blocks instead of with a garbage collector.

```zeus run
def split(text: String) -> String[]
  let words: String[] = []
  start = 0
  for i in 0..text.bytesize
    if i == text.bytesize or text.byte(i) == 32
      words.push(text.byteslice(start, i - start))
      start = i + 1
    end
  end
  words
end

let longest: String[] = []
for line in ["a sky full of thunder", "bolt after bolt"]
  arena
    best = ""
    for word in split(line)
      best = word if word.length > best.length
    end
    longest.push_copy(best)
  end
end
print(longest[0], longest[1])
```

```output
thunder after
```

The shaded lines run in an `arena`: everything they allocate, the array that `split` returns included, is freed in one step at the `end`. The compiler refuses a program that would use such a value afterwards, so `push_copy` copies the word to where `longest` lives. [Memory](/docs/memory) explains the rule.

## Which language for what

| | Soli | Zeus |
|---|---|---|
| Runs | on a virtual machine, with typed numeric functions compiled as they load | compiled by LLVM before it runs |
| Types | optional | always known, mostly deduced |
| Memory | managed for you | arenas |
| Good at | routes, models, views, interfaces, calls to AI models | arrays, bytes, text and numbers in bulk |

They meet in a shared library: `zeus build --lib` compiles functions that a [C program](/docs/c) or a [Soli application](/docs/soli) can call. With `--wasm` the same functions run [in the browser](/docs/browser).

## What to expect

On arrays Zeus runs at about the speed of C: a prime sieve over 50 million entries takes 285 ms, against 266 ms in C. Called from Soli, it counts the words of a text about 175 times faster than Soli does. On code that is only integer arithmetic there is less to gain, because Soli compiles it too. A program of a hundred lines builds in about 75 ms, and `zeus check` finds its errors in one. [Performance](/docs/performance) has the measurements and how to repeat them.

Zeus is at version 0.2.0 and runs on Linux and macOS. The [changelog](/docs/changelog) says what each version brings. [What is missing](/docs/language#not-in-the-language-yet) is listed with the language.
