# Basics

The syntax is Soli's. This page describes what Zeus accepts, and [ends with the differences](#differences-from-soli). The [specification](/docs/specification) has the exact rules, the grammar and the list of all the functions.

New to Zeus? Start with the [15-minute tutorial](/docs/tutorial). To look up a method by name or signature, open the [standard library](/docs/api).

The rest of the language has its own pages:

| Page | |
|---|---|
| [Structs and enums](/docs/structs) | their methods, and functions for any type |
| [Arrays and hashes](/docs/arrays) | and the blocks that go through them |
| [Texts, files and JSON](/docs/texts) | what goes in and out of a program |
| [Errors and tests](/docs/tests) | values that can be absent, `throw` and `try`, `zeus test` |
| [Memory](/docs/memory) | arenas, and what a library keeps between two calls |
| [Several cores](/docs/cores) | `parallel for`, and vectors |
| [The graphics card](/docs/graphics-card) | `gpu for` |

## Types

| Type | Holds | Example |
|---|---|---|
| `Int` | a signed integer of 64 bits | `42`, `1_000`, `0xff`, `0b101` |
| `Float` | a number of 64 bits, IEEE 754 | `2.5`, `1.5e-7` |
| `Float32` | the same in 32 bits, about 7 digits | `2.5.to_f32` |
| `Bool` | `true` or `false` | `n > 0` |
| `Byte` | an integer from 0 to 255 | `65.to_byte` |
| `Int8`, `Int16`, `Int32`, `Float16` | [numbers that take less room](#compact-numbers) | `n.to_i32` |
| `Float32x8`, `Floatx4` | [several floats at once](/docs/cores#vectors) | `Floatx4.new(0)` |
| `String` | UTF-8 text that cannot change | `"n = #{n}"` |
| `T[]` | an array of `T`, which can itself be an array | `[1, 2]`, `[[1], [2]]` |
| a struct | named fields | `Point.new(1.0, 2.0)` |
| `T?` | a `T`, or [`nil`](/docs/tests#values-that-can-be-absent) | `let age: Int? = nil` |

An `Int` becomes a `Float` or a `Float32` where one is needed, and a `Float32` becomes a `Float`. Every other conversion is written: `to_i`, `to_f`, `to_f32`, `to_s`, `to_byte`.

`Byte` is for storage. Arithmetic on bytes gives an `Int`, so storing the result back takes `.to_byte`, which keeps the low 8 bits.

`Float32` is for large arrays, such as the vectors of an AI model: they take half the memory, and a processor computes twice as many at once. Two `Float32` give a `Float32`, a `Float32` with a `Float` gives a `Float`, and a number written in the source takes the type of the other side.

```zeus run
let weights: Float32[] = [0.5, 1, 0.1]
weights[0] *= 3
mean = weights.sum / weights.length
print(weights[0], weights[2], mean.to_f32)
```

```output
1.5 0.1 0.8666667
```

### Compact numbers

`Int8`, `Int16` and `Int32` have 8, 16 and 32 bits with a sign, and `Float16` has 16 bits, about 3 digits. Like `Byte`, they are for storage: the weights of a model, samples of a sound, indexes. Reading one gives an `Int`, or a `Float32` for a `Float16`, and all the arithmetic is on those.

```zeus run
let weights: Float32[] = [0.52, -1.0, 0.031]
let small: Int8[] = weights.map { |w| (w * 127.0).round.clamp(-127, 127).to_i8 }
print(small, small.dot(small), small[0] * 1000)
let half: Float16 = 0.1
print(half, half + 1)
```

```output
[66, -127, 4] 20501 66000
0.099975586 1.0999756
```

- `n.to_i8`, `n.to_i16` and `n.to_i32` stop the program when the number does not fit. After a `clamp` that makes it fit, the test costs nothing. `x.to_f16` gives the nearest number.
- A number written in the source is checked by the compiler: `let x: Int8 = 200` is an error.
- `sum` and `dot` compute with these types directly. The `dot` of two `Int8[]` reads 27 billion numbers per second.

## Variables and constants

Assigning to a new name creates a variable. Its type is the type of the first value, and it keeps it. Use `let` to say the type yourself, which an empty array requires.

```zeus run
const LIMIT = 4 * 1024

total = 0
let ratio: Float = 3
let names: String[] = []
names.push("Ada")
total += names.length
print(total, ratio / 2, LIMIT)
```

```output
1 1.5 4096
```

A variable made inside a block ends with the block. A constant is a literal, or arithmetic on literals and other constants, computed by the compiler. Constants can be declared in any order.

A function sees its parameters, its own variables and the constants. It does not see the variables of the top level.

## Functions

Parameters have types, and so does the result when there is one. The last expression is the result; `return` leaves early.

```zeus run
def clamp(x: Int, low: Int, high: Int) -> Int
  return low if x < low
  return high if x > high

  x
end

def report(label: String, x: Int)
  print("#{label}: #{x}")
end

report("clamped", clamp(300, 0, 255))
```

```output
clamped: 255
```

Functions can be defined in any order and call each other. A call always has parentheses, even without arguments. A name can end with `?`, as in `def even?(n: Int) -> Bool`. A function can also receive a [block](/docs/arrays#in-your-own-functions), or work [for any type](/docs/structs#functions-for-any-type).

### Pure functions

This feature requires a [source build](/docs/getting-started#build-the-compiler) after 1.3.0.

Write `pure def` (or `pure export def`) to let the compiler prove a function has no external side effects: it cannot print, read or change the system (`File`, `clock()`, `Math.random`), use `keep` state, call C (`extern`), or mutate a parameter or field it receives. If it stores a received array in another container where Zeus stops following it, the compiler reports [`E0218`](/docs/errors#e0218) and suggests copying it with `.slice`. A block passed to a `pure` function counts its own side effects for the caller that wrote it.

`pure` is contextual, so it can still be used as an ordinary variable name.

## Control flow

```zeus run
for i in 0..2  # 0, 1, 2
  next if i == 1

  print("i = #{i}")
end

for i in 0...2  # 0, 1
  print(i)
end

for word in ["bolt", "sky"]
  if word.length > 3
    print("long", word)
  elsif word.length == 3
    print("three", word)
  else
    print("short", word)
  end
end

n = 100
while true
  n /= 2
  break if n < 10
end
print(n) unless n == 0
```

```output
i = 0
i = 2
0
1
long bolt
three sky
6
```

A condition is a `Bool`: write `n != 0` or `xs.length > 0`. The variable of a `for` cannot be assigned. `and`, `or`, `not` and `&&`, `||`, `!` mean the same thing, and stop as soon as the answer is known.

`case` compares one value with several, or with ranges. An `if`, a `case` or a [`match`](/docs/structs#enums) can also give a value: the last expression of the way it takes.

```zeus run
def kind(c: Int) -> String
  case c
  when 48..57 then "digit"
  when 9, 10, 32 then "space"
  when 97...123
    "letter"
  else "other"
  end
end

word = "a 7"
print(kind(word.byte(0)), kind(word.byte(1)), kind(word.byte(2)))

n = 12
size = if n > 10
  "large"
else
  "small"
end
print(size)
```

```output
letter space digit
large
```

Every way has to give a value of the same type, or to leave with `return`, `next`, `break` or `throw`. A [`try`](/docs/tests#errors) can give a value too. `case` alone, without a value after it, runs the first `when` whose condition is true.

## Several files

```zeus in shapes.zs
struct Square
  side: Float
end

def area(s: Square) -> Float
  s.side * s.side
end
```

With this in `shapes.zs`, a file beside it can use what it declares:

```zeus run
import "./shapes.zs"

print(area(Square.new(side: 3.0)))
```

```output
9
```

The path starts from the folder of the file that imports. An imported file only declares: functions, structs, constants, and its own imports. Two files may import each other.

- A name means one thing in the whole program: two files cannot both define `area`.
- A file sees only the files it imports itself, not what those import.
- A function or a constant whose name starts with `_` is for its own file. Another file can have one with the same name.

A library made with `--lib` has the `export def` functions of all its files.

## Print and compare

`print`, `"#{x}"` and `==` work on values that hold others:

```zeus run
struct Point
  x: Int
  name: String?
end

points = [Point.new(1, "a"), Point.new(2, nil)]
print(points)
print({"a": [1, 2], "b": [3]})
print(points[0] == Point.new(1, "a"), [1, 2] == [2, 1])

names = ["Ada", "Alan"]
print(names, names.inspect)
```

```output
[Point(x: 1, name: "a"), Point(x: 2, name: null)]
{a => [1, 2], b => [3]}
true false
[Ada, Alan] ["Ada", "Alan"]
```

- `x.inspect` is the text to read while looking for an error: strings have their quotes, and `\n` is visible.
- `x.to_s` is what `print` writes. A struct that has its own method `to_s`, or `inspect`, is written with it.
- `==` looks at all that a value holds. The order of the pairs of a hash does not count.

## Numbers

```zeus run
print(7 / 2, -7 / 2, -7 % 3, 7 / 2.0)
print(2.5.round, 2.7.floor, 2.2.ceil, 9.7.to_i)
print(2.sqrt, (-3).abs, 300.to_byte)
print(1 << 10, 0xff & 0x0f, 6 ^ 3, 5 | 2)
print(3.14159.round(2), 12.clamp(0, 10), [2, 9, 4].max, 255.to_s(16))
```

```output
3 -3 -1 3.5
3 2 3 9
1.4142135623730951 3 44
1024 15 5 7
3.14 10 9 ff
```

`x.clamp(low, high)` keeps a number between two others. For the smallest or the largest of two values, write `[a, b].min` or `[a, b].max`, as in Soli. `x.round(2)` rounds the digits that `print` shows, so `1.005.round(2)` is `1.01`.

From the tightest to the loosest: `* / %`, `+ -`, `<< >>`, `&`, `| ^`, comparisons, `== !=`, `and`, `or`. So `flags & 1 == 1` tests the bit, unlike in C.

Integer division drops the remainder. An integer that no longer fits in 64 bits, or is divided by zero, stops the program. A `Float` never does: it becomes `inf` or `nan`. A shift uses the low 6 bits of its count.

### Mathematics

```zeus run
print(2.pow(10), 2.pow(0.5), 1.5.pow(2))
print(Math.sin(Math.pi / 6.0), Math.exp(1), Math.log(2), Math.atan2(1.0, 1.0))
print(7.odd?, 0.zero?, (-3).negative?, 2.5.between?(2, 3), 21.gcd(14), 4.lcm(6))
print(Math.log(-1.0).nan?, Math.log(0.0).infinite?, Math.random < 1.0)
```

```output
1024 1.4142135623730951 2.25
0.49999999999999994 2.718281828459045 0.6931471805599453 0.7853981633974483
true true true true 7 12
true true true
```

- `Math` has `sin`, `cos`, `tan`, `asin`, `acos`, `atan`, `sinh`, `cosh`, `tanh`, `exp`, `log`, `log2`, `log10`, `cbrt`, `atan2` and `hypot`. They give a `Float`, or a `Float32` when they get one. `log` is the natural one.
- On `Float32`, `exp`, `log` and `tanh` are several times faster than the others, and in a loop the processor computes 4 or 8 at once: 0.8 ns for an `exp`, 0.3 with `--native`. They give the same digits on every machine. The last digit can be off by one, and that of `tanh` by three.
- `Math.pi` and `Math.e` are constants, and `const` can use them.
- `Math.random` gives a `Float` from 0, included, to 1, excluded. Each run gives others, and so does each thread.
- An `Int` to the power of an `Int` is an `Int`. A negative power stops the program: write `n.to_f.pow(-1)`. There is no operator `**`.
- What a number does by itself is a method: `x.sqrt`, `x.abs`, `x.floor`, `x.pow(y)`. `Math.sqrt(x)` is an error, which [`zeus fix`](/docs/command-line#fix) corrects.

## Built-in functions

| Function | Does |
|---|---|
| `print(a, b, …)` | writes the values separated by spaces, then a new line |
| `len(x)` | the length of an array or a string |
| `swap(xs, i, j)` | exchanges two elements |
| `int(x)`, `float(x)` | a number, from [a text](/docs/texts#numbers-in-a-text) or from another number |
| `clock()` | seconds, as a `Float`, to measure a duration |
| `assert(condition)` | stops the program when the condition is false. There are [others](/docs/tests#tests) |

## Differences from Soli

A program that uses only what the two languages share prints the same thing in both, and the test suite checks it. They differ here:

- A condition must be a `Bool`. There is no truthiness: write `x != nil`, not `if x`.
- A value that may be `nil` has a type that says so, and the compiler asks for a test. In Soli, using `nil` stops the program.
- A variable keeps its type, and one made in a block ends with it.
- The fields of a struct can be assigned, and a struct can have methods and types such as `<T>`. In Soli, only classes have them.
- `File.glob` sorts the names and gives them as they were asked, without `./`. `File.read` accepts any bytes. `File.write` and the others that change a file give no value.
- `JSON.parse` gives the type that is needed, or a `Json`. In Soli it gives hashes and arrays that hold anything.
- `Array.new(n, value)`, `File.read_part`, `System.status`, `System.warn`, `exit`, `swap`, `push_copy`, `keep` and `parallel for` exist only in Zeus.
- An enum is shown as the program writes it: `Shape.Circle(1.5)`.
- `h[k]` is an error when the key is missing. `h.get(k)` gives `nil`, as in Soli. `delete` gives no value.
- A file uses only the names of the files it imports. In Soli every imported name is visible everywhere.
- An error is a text, and there is one `catch` for all of them. In Soli it can be an object, and a `catch` can choose its class.
- A method that fails changes nothing in its struct. In Soli, what it did before the error stays.
- A `finally` cannot contain a `return`, or a `break` or a `next` that leaves it.
- A `return` inside a block is refused. In Soli it leaves only the block.
- `next` and `break` work in the block of `each`, and are refused in a block that gives a value.
- A block cannot be kept in a variable.
- A `Float` divided by zero is `inf`, not an error.
- A negative index is an error, except for a literal such as `xs[-1]`. A text has no `[]`: write `s.substring(i, i + 1)`, or `for c in s`.
- An integer that overflows stops the program.
- A `match` that forgets a case is refused, where Soli warns, and an `if` that gives a value needs an `else`. The arms can be separated by new lines alone, and can be a `return`, a `next` or a `break`.
- A pattern is one of those [listed here](/docs/structs#enums): there are none for arrays, for hashes or for types.
- A value of an enum is read with `match`, not with `s.radius`.

## Not in the language yet

Threads that live longer than a loop, and [the graphics card](/docs/graphics-card) in a program on macOS: there, `gpu for` runs on the cores. There are no classes: a struct has [methods](/docs/structs#methods), but no parent. The compiler runs on Linux, macOS and [Windows](/docs/getting-started#on-windows).
