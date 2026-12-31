# The graphics card

`gpu for` distributes independent loop iterations across the GPU. Native programs use Vulkan on Linux and Windows. Browsers use WebGPU. Native macOS programs and machines without a supported GPU use CPU cores.

```zeus run
def turns(x: Float32, y: Float32) -> Int
  let a: Float32 = 0
  let b: Float32 = 0
  n = 0
  while n < 256 and a * a + b * b < 4
    let next_a: Float32 = a * a - b * b + x
    b = a * b * 2 + y
    a = next_a
    n += 1
  end
  n
end

def mandelbrot(width: Int, height: Int) -> Int[]
  out = Array.new(width * height, 0)
  gpu for i in 0...width * height
    x = (i % width).to_f32 * 3 / width - 2
    y = (i / width).to_f32 * 2 / height - 1
    out[i] = turns(x, y)
  end
  out
end

print(mandelbrot(4, 3))
```

```output
[1, 3, 4, 4, 1, 18, 256, 256, 1, 18, 256, 256]
```

It follows the rules of `parallel for`: a turn writes its own element or its row, and can add to a [total](/docs/cores#totals). The answer is the same too, except the last digits of a `Float32`, and what a card makes of an infinity or a `nan`.

A program or a library reaches the card through Vulkan on Linux and Windows, where the driver of the card brings it, and [a page](/docs/browser#the-graphics-card) through WebGPU. Without a card, and in a program on macOS, `gpu for` runs on all the cores, as `parallel for` does. So a program is written once, and tested without a card.

## What a turn can do

A card is made for simple turns, all alike. In one, the compiler accepts:

- `Float32`, `Bool`, `Int` and the [compact numbers](/docs/language#compact-numbers), and structs of them made by the turn. There is no `Float`: write `i.to_f32 * 0.5`, or give a type to the variable.
- What is outside of the loop: these numbers, structs of them, and arrays of these numbers by the name of a variable. A turn makes no array, text or hash.
- `if`, `while`, `for`, and calls of functions that follow the same rules. A function that calls itself is refused, and so is a `try`.
- `sqrt`, `abs`, `floor`, `ceil`, `round`, `pow`, `min`, `max`, and the functions of `Math` but `cbrt`.

[E0217](/docs/errors#e0217) shows what to write instead of the rest.

An `Int` has 32 bits on the card. When a number needs more, when an index is wrong, when a turn fails or when a `while` turns more than 20 million times, the card gives the loop back, and the cores run it from its start. You get the right number, or the error with its place. It only costs time, so a loop with large numbers is better with `parallel for`.

## Arrays stay there

An array goes to the card with the first loop that uses it, and stays there. The next `gpu for` finds it, and it comes back when the cores look at it. So keep the steps of a computation in `gpu for`, one after the other, and read the result at the end:

```zeus run
def spread(heat: Float32[], steps: Int) -> Float32[]
  n = heat.length
  now = heat
  let after: Float32[] = Array.new(n, 0)
  for step in 0...steps
    gpu for i in 0...n
      left = now[[i - 1, 0].max]
      right = now[[i + 1, n - 1].min]
      after[i] = (left + now[i] * 2 + right) / 4
    end
    before = now
    now = after
    after = before
  end
  now
end

print(spread([0, 0, 64, 0, 0], 2))
```

```output
[4, 16, 24, 16, 4]
```

## Many turns, and tables

The card does best with many turns. When the turn is a loop itself, as in a product of matrices written with [a row](/docs/cores#rows) for each turn, the compiler looks at the columns too. If they do not need each other, the card runs rows and columns together, and reads once what several of them share:

```zeus run
def product(a: Float32[], b: Float32[], n: Int) -> Float32[]
  let c: Float32[] = Array.new(n * n, 0)
  gpu for i in 0...n
    for j in 0...n
      let sum: Float32 = 0
      for k in 0...n
        sum += a[i * n + k] * b[k * n + j]
      end
      c[i * n + j] = sum
    end
  end
  c
end

print(product([1, 2, 3, 4], [5, 6, 7, 8], 2))
```

```output
[19, 22, 43, 50]
```

It does the same for three loops, one in the other, when each turn of the first one is such a product. One loop on ten tables is faster than ten loops on one.

Some cards multiply matrices of 16 by 16 numbers in one instruction. The product above takes it by itself when `a` and `b` are `Float16[]`, and so do numbers of 8 bits in blocks that each have a scale, as in [a language model](/docs/performance#a-language-model). These instructions round in their own way: a sum of products of `Float16` can have other last digits, even when all the numbers are whole.

Leave a gap after each row of a large table when the rows are 1,024 bytes long, or another power of two above. The memory of a card is in several parts, which take turns every few hundred bytes, and rows that are so far apart all start in the same one. A table of 3,072 rows of 1,024 numbers of 8 bits, times 32 rows, takes 168 µs, and 85 when 128 bytes stay empty after each row: `xs[row * (1024 + 128) + j]`.

## When it is worth it

To start a loop there and wait for it takes about 0.05 ms in a program and 0.2 in a browser, and the first trip of an array more. A loop that the cores do in less stays faster with `parallel for`.

A program with many loops in a row does not wait for each one. When nothing in a loop can fail but an index at one of its ends, the cores look at these ends first, then the program sends the loop to the card and goes on. The next one takes about 0.01 ms to leave. The program waits when it reads an array that a loop has written. For this, keep to `Float32` numbers, to indexes that are sums and products of the counters, and to inner loops whose ends are not in an array. Read the arrays in the loop itself, and not in a function that it calls.

## What the card says

A program opens the card while it starts, which takes about 15 ms here. Its first loop waits for that, one second at most. After it, the cores do the loops until the card is ready. The variable `ZEUS_CARD` of the environment changes this, with one or several of these words:

- `say` tells at the end which card it was, and what became of the loops
- `time` adds how long the card worked for each loop, the longest first
- `off` leaves every loop to the cores
- `wait` waits for the card as long as it takes
- `soft` waits too, and accepts a card that the processor plays, as Mesa has one: it is slow, and good for tests

```bash
ZEUS_CARD=say ./mandelbrot
```

```text
graphics card: AMD Radeon 780M Graphics (RADV PHOENIX), loops: 1, given back to the cores: 0
```

To make a program faster, start with `time`. The times are those of the clock of the card, without the copies and the wait. A long loop goes there in parts, and each part counts as one time:

```bash
ZEUS_CARD=wait,time ./temple
```

```text
graphics card: AMD Radeon 780M Graphics (RADV PHOENIX), loops: 120, given back to the cores: 0
at work: 365.4 ms, between two loops: 117.5 ms
     261.2 ms      66 times  examples/temple.zs:302
     104.3 ms      65 times  examples/temple.zs:295
```

## In a library

In a library, an array from Soli, Python, [Ruby](/docs/ruby) or C goes to the card and returns at each call: put the loop on the steps inside the function. One thread has the card at a time, and the calls of the others use the cores.
