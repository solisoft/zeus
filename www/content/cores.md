# Several cores

Use `parallel for` to distribute independent iterations across CPU cores. For operations on several values per instruction, see [vectors](#vectors). Measure both versions with the [profiling tools](/docs/command-line#debug-and-profile).

```zeus run
def collatz(n: Int) -> Int
  steps = 0
  while n > 1
    if n % 2 == 0
      n /= 2
    else
      n = 3 * n + 1
    end
    steps += 1
  end
  steps
end

steps = Array.new(100000, 0)
parallel for i in 0...steps.length
  steps[i] = collatz(i + 1)
end
print(steps.sum, steps[26])
```

```output
10753840 111
```

The result is the one of the same loop without `parallel`. To make sure of it, the compiler refuses a turn that could touch what another one uses:

- A turn can write `xs[i]`, its own element, or a field of it. It can also write [a row or a column](#rows). It cannot write another element, or `push` to an array from outside.
- It can add to a [total](#totals). It cannot change a variable from outside in another way.
- It can read everything else. Of an array that the loop writes, it can only read what it writes, and `xs.length`.
- It can read files. It cannot write them, read the input, `print` or `exit`, nor leave the loop with `break` or `return`. `next` ends the turn.
- The functions it calls follow the same rules.

[E0214](/docs/errors#e0214) shows what to write instead. Two variables may hold the same array, and only the running program knows: the loop checks it before its first turn.

Each turn has its own arena. What it builds is freed when it ends, so it can leave numbers, `Bool` and structs of them, but not a text it has just made.

When a turn fails, the others stop, and the error is always the one of the first turn that fails, in the order of the loop.

## Rows

A matrix is one array, with a row after the other. A turn can have a whole row of `n` elements:

```zeus run
def product(a: Float32[], b: Float32[], n: Int) -> Float32[]
  let c: Float32[] = Array.new(n * n, 0)
  parallel for i in 0...n
    for k in 0...n
      x = a[i * n + k]
      for j in 0...n
        c[i * n + j] += x * b[k * n + j]
      end
    end
  end
  c
end

print(product([1, 2, 3, 4], [5, 6, 7, 8], 2))
```

```output
[19, 22, 43, 50]
```

The compiler wants to see that no other turn has the element. The index is `i * n + j`, where `j` counts in a loop that stops before `n`, and `n` is a number or a variable that no turn changes. The order of the terms does not matter, and a part can be in a variable, as in `row = i * n`. All the places where the loop uses this array have the same `n`.

A turn can have a column too, `xs[j * n + i]`, when the loop is on `0...n`.

A row can have rows itself, as in `xs[(i * rows + j) * columns + k]`, with `j` in `0...rows` and `k` in `0...columns`. A turn can also leave a part of its row to nobody: `j` in `1...n - 1` leaves both ends, and `xs[(i * heads + head) * n + j]` is one row out of `heads`. The program then looks before the loop that `heads` is not 0.

In the same way, a turn can have several columns side by side: `xs[(row * n + i) * m + k]`, with `k` in `0...m`, when the loop is on `0...n`.

All of these can go after a start that is the same for all the turns: `xs[start + i]`, `xs[start + i * n + j]` or `xs[i - 1]`. The start is then the same wherever the loop uses this array:

```zeus run
# Writes `more` in `all`, from `start` on.
def put_at(all: Int[], more: Int[], start: Int)
  parallel for i in 0...more.length
    all[start + i] = more[i] * 10
  end
end

let all: Int[] = Array.new(6, 0)
put_at(all, [1, 2, 3], 2)
print(all)
```

```output
[0, 0, 10, 20, 30, 0]
```

A turn can use its own row from some place on: `xs[i * n + from + j]`. How far that goes is not known before the program runs, so the program looks before the loop, and stops when a turn would go out of its row:

```zeus run
# Each table has room for `most` rows. The new ones go after the `seen` first.
def keep(tables: Int[], most: Int, width: Int, seen: Int, new: Int)
  parallel for t in 0...tables.length / (most * width)
    for row in 0...new
      for i in 0...width
        tables[(t * most + seen + row) * width + i] = t * 10 + seen + row
      end
    end
  end
end

tables = Array.new(2 * 3 * 2, 0)
keep(tables, 3, 2, 0, 1)
keep(tables, 3, 2, 1, 2)
print(tables)
```

```output
[0, 0, 1, 1, 2, 2, 10, 10, 11, 11, 12, 12]
```

For [vectors](#vectors), the index is `i * n + j * 8`, where `j` is one of `0...n / 8`. A second loop on `n / 8 * 8...n` does the elements that are left. To compute several vectors in a turn, take steps of 64: `i * n + j * 64 + 8`, with `j` in `0...n / 64`.

Two matrices of 512 by 512 take 1.9 ms on 8 cores, and 9.2 without `parallel`.

## Totals

The turns can add to a variable from outside, or keep the best value:

```zeus run
def f(x: Float) -> Float
  4.0 / (1.0 + x * x)
end

n = 1000000
sum = 0.0
best = 0.0
odd = 0
parallel for i in 0...n
  y = f((i + 0.5) / n)
  sum += y
  best = [best, y].max
  odd += 1 if (y * 1000.0).to_i % 2 == 1
end
print((sum / n).round(9), best.round(3), odd)
```

```output
3.141592654 4 505864
```

- The ways are `total += x`, `total -= x`, `total *= x`, `best = [best, x].min` and `best = [best, x].max`, for an `Int`, a `Float` or a `Float32`. One variable is changed in one way.
- The loop cannot read the total: the other turns are changing it.
- The turns are cut in 1024 parts, in order. Each part adds up on its own, and the parts are added in order at the end. So the answer is the same with any number of cores. For floats, its last digits can differ from those of the loop without `parallel`, which adds in another order.
- When a turn fails, the totals keep the value they had before the loop.

The first loop starts the threads, which takes about 0.1 ms. They stay for the next ones: a loop then costs about 5 µs more than its turns, and up to 60 µs if the threads had time to fall asleep. A loop of many short turns stays on one core when it would gain nothing. Inside a parallel loop, another one runs on the core of its turn. Set `ZEUS_THREADS` to use fewer threads. In a browser, [the page has to allow them](/docs/browser#several-cores).

## Vectors

A processor has instructions that compute with several floats at once. The compiler uses them by itself in a loop such as `ys[i] = xs[i] * 2.0`. It cannot when the loop adds up floats: the additions would come in another order, and the last digits would change. `Float32x8` holds 8 `Float32`, `Floatx4` holds 4 `Float`, and the program says what to do with them:

```zeus run
# The square of the distance between two points.
def distance(xs: Float32[], ys: Float32[]) -> Float
  assert(xs.length == ys.length)
  sums = Float32x8.new(0)
  i = 0
  while i + 8 <= xs.length
    gap = xs.load(i) - ys.load(i)
    sums += gap * gap
    i += 8
  end
  # Those that do not fill a vector.
  total = sums.sum
  while i < xs.length
    gap = xs[i] - ys[i]
    total += gap * gap
    i += 1
  end
  total
end

let xs: Float32[] = [1, 2, 3, 4, 5, 6, 7, 8, 9]
let ys: Float32[] = [2, 2, 2, 2, 2, 2, 2, 2, 2]
print(distance(xs, ys))
```

```output
141
```

| Expression | Gives |
|---|---|
| `Floatx4.new(x)`, `Floatx4.new(a, b, c, d)` | the same number in every lane, or one for each |
| `xs.load(i)`, `xs.store(i, v)` | the elements from `i` on, as a vector; writes a vector in their place |
| `v + w`, `v - w`, `v * 2`, `1 / v`, `-v` | the result for each lane. A number counts for all of them |
| `[v, w].min`, `[v, 0].max` | the lowest or the highest of each lane |
| `v.abs`, `v.sqrt` | the same for each lane |
| `Math.exp(v)`, `Math.log(v)`, `Math.tanh(v)` | the same for each lane of a `Float32x8` |
| `v.sum`, `v.min`, `v.max` | one number from all the lanes. The sum is a `Float` |
| `v[i]`, `v.to_a` | one lane; all of them, as an array |
| `v == w` | whether all the lanes are equal |

- `load` works on a `Float32[]`, which gives a `Float32x8`, and on a `Float[]`, which gives a `Floatx4`. The elements must all be there, or the program stops.
- A vector is a value, like a number: a function can take one or return one, and an array or a struct can hold one.
- The answers are the same on every machine. One with shorter vectors does the work in several steps, and no machine joins `a * b + c` in one instruction, which would round it differently.

On 4096 numbers, this function takes 0.09 ns for each one, and the loop without vectors 0.67, in Zeus as in C. With `--native` and a second vector of sums, so that an addition does not wait for the one before, it takes 0.05.
