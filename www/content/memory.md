# Memory

Zeus has no garbage collector and no `free`. Memory is allocated in arenas, an arena is freed in one step, and the compiler checks that nothing uses it afterwards.

## Arenas

A function allocates in the arena of its caller, so it can return what it builds. An `arena` block opens a new one, freed when the block ends, however it ends: at its last line, with `return`, `break` or `next`.

```zeus run
def squares(n: Int) -> Int[]
  let out: Int[] = []
  for i in 0...n
    out.push(i * i)
  end
  out
end

total = 0
for round in 1..1000
  arena
    xs = squares(100)
    total += xs[-1]
  end
end
print(total)
```

```output
9801000
```

The program uses the memory of one round, not of a thousand. Without the `arena` it would print the same number and keep every array until the end.

On this site, code inside an `arena` is shaded, one shade darker for each level.

What allocates: arrays and hashes, `push` and a new key when they grow, `map`, `filter`, `sort` and `sort_by`, strings built with `+`, `#{}`, `join` or `replace`, and `bytes`. `split`, `lines` and `chars` make an array, and no copy of the text. Numbers, structs and what gives one part of a text, such as `trim` or `substring`, do not allocate.

## What the compiler refuses

Each value has a depth: how long the memory behind it lasts. Text written in the program lasts for ever, then come the caller's arena and each `arena` block. Two rules follow.

### A value cannot outlive its arena

```zeus E0301
def label(n: Int) -> String
  arena
    text = "n=#{n}"
    return text
  end
end

print(label(1))
```

```error
error[E0301]: this value is freed when its `arena` ends, before the caller gets it
 --> main.zs:4:12
  |
4 |     return text
  |            ^^^^
  = help: build what you return outside the `arena` block, and keep only the scratch work inside
```

### An array cannot hold something that dies before it

```zeus E0302
let kept: String[] = []
for i in 0...3
  arena
    kept.push("line #{i}")
  end
end
```

```error
error[E0302]: this value may be freed before `kept`, which would still point at it
 --> main.zs:4:15
  |
4 |     kept.push("line #{i}")
  |               ^^^^^^^^^^^
  = help: `push_copy` copies the string to where the array lives
  = `zeus fix` can apply this: `push_copy`
```

A function can store something new in an array it is given. It does not know how long the array lives, but each call does, so the calls are checked: the array must have been made in the arena of the call.

```zeus E0302
def keep(names: String[], n: Int)
  names.push("line #{n}")
end

let all: String[] = []
keep(all, 1)
arena
  keep(all, 2)
end
```

```error
error[E0302]: `keep` keeps a value in an array that lives longer than this `arena`
 --> main.zs:8:3
  |
8 |   keep(all, 2)
  |   ^^^^^^^^^^^^
  = help: `push_copy` at main.zs:2 copies the string to where the array lives
  = `zeus fix` can apply this: `push_copy`
```

## Ways out

The check works on bounds, not on what the program really does, so it also refuses some correct programs. These are the usual answers:

- Copy a string with `push_copy`. It is made in the arena of the array.
- Put a string in a hash, as a key or as a value: `h[k] = text` copies it when it would not live as long as the hash.
- Exchange two elements with `swap(xs, i, j)`: both already live in the array.
- Build the value before the `arena` block, and keep only the scratch work inside.
- Fill what a library [keeps from one call to the next](/docs/language#what-a-library-keeps) with numbers and copies: it outlives every call.
- Return numbers and structs of numbers. They hold no memory, so they leave an arena freely.

```zeus run
struct Range
  low: Int
  high: Int
end

def bounds(text: String) -> Range
  arena
    bytes = text.bytes
    low = 255
    high = 0
    for b in bytes
      low = b.to_i if b < low
      high = b.to_i if b > high
    end
    return Range.new(low, high)
  end
end

r = bounds("thunder")
print(r.low, r.high)
```

```output
100 117
```

## When to open an arena

Open one around the body of a loop that allocates and runs many times, and around scratch work in a long function. Opening and closing one costs a few instructions, and an arena in a loop reuses its first 64 KB, so small rounds never ask the system for memory.

A program that allocates little needs none: everything is freed when it ends.
