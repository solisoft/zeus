# Compiler errors

Errors come in two kinds: the ones the compiler reports, which have a code, and the ones that stop a running program.

Use **Ctrl K** or **Cmd K** and enter a code such as `E0218` to jump to its explanation. After editing the file, run `zeus check` with its path to verify the fix.

The compiler reports all the errors of a program at once, in every file. Those of syntax come alone: once they are corrected, it looks for the others.

## Syntax

### E0101: unexpected text

Something does not belong there: an unknown character, a string that is never closed, a number too large for 64 bits, a word in the wrong place.

```zeus E0101
x = 5 +* 3
```

### E0102: a parameter without a type

```zeus E0102
def double(n) -> Int
  n * 2
end
```

Write `n: Int`.

### E0103: a block without `end`

The error points at the block that was left open. The compiler finds it by its indentation: it was to end before the first line that is not deeper than its start.

```zeus E0103
def sign(n: Int) -> Int
  if n < 0
    return -1
  1
end
```

### E0104: a file that cannot be imported

The path starts from the folder of the file that contains the `import`.

```zeus E0104
import "./nowhere.zs"
```

### E0105: an imported file that runs something

An imported file declares functions, structs and constants. With this in `greet.zs`:

```zeus in greet.zs
print("hello")
```

```zeus E0105
import "./greet.zs"
```

Put the statement in a function, and call it from the file that you run.

## Names and types

### E0201: unknown name

There is no variable, function or type of that name here. A function does not see the variables of the top level, and a variable made in a block ends with it.

```zeus E0201
count = 3
print(cuont)
```

### E0202: wrong type

By far the most common one: a value does not have the type its place needs.

```zeus E0202
n = 3
if n
  print("yes")
end
```

```error
error[E0202]: a condition is a Bool, and this is Int
 --> main.zs:2:4
  |
2 | if n
  |    ^
  = help: compare it, as in `n != 0` or `xs.length > 0`
```

Convert with `to_i`, `to_f`, `to_s` or `to_byte`, and put values into text with `"#{n}"`.

### E0203: wrong arguments

A call has too many arguments or too few, or a struct is built without one of its fields. The same goes for a [block](/docs/arrays#blocks) that has too many variables, or that is given to a function that takes none.

```zeus E0203
struct Point
  x: Float
  y: Float
end

p = Point.new(1.0)
```

### E0204: unknown field or method

```zeus E0204
xs = [1, 2]
print(xs.lenght)
```

The message lists what the type has, and suggests the closest name.

### E0207: a name that cannot be used

The name is already taken, is built in, or belongs to a `for` loop, whose variable cannot be assigned.

```zeus E0207
for x in [1, 2]
  x += 1
end
```

The same code refuses a [method](/docs/structs#methods) that would change a value that nothing keeps.

```zeus E0207
struct Counter
  n: Int

  def up
    @n += 1
  end
end

Counter.new(0).up
```

A function that uses what the library [keeps](/docs/memory#what-a-library-keeps) is for its host, and the others cannot call it.

```zeus E0207
keep count = 0

export def add -> Int
  count += 1
  count
end

export def add_ten -> Int
  add() + 9
end
```

### E0209: a struct that contains itself

Its size would be infinite. Keep an index into an array.

```zeus E0209
struct Node
  value: Int
  next: Node
end
```

### E0210: a constant that is not constant

A constant is a literal or arithmetic on literals and other constants. Its value cannot need itself.

```zeus E0210
const START = clock()
```

### E0211: a type that cannot cross to C

`extern def` takes and returns numbers and `Bool`. `export def` also takes `String` and arrays of numbers, and can return any of these.

```zeus E0211
export def words(text: String) -> String[]
  [text]
end
```

Return one `String` with a separator, or the positions of the words in an `Int[]`.

### E0212: an empty array, an empty hash or `nil` without a type

```zeus E0212
xs = []
```

Write `let xs: Int[] = []`, `let h: Hash<String, Int> = {}`, or `let x: Int? = nil`.

### E0213: a type that a function cannot take

A function or a struct [for any type](/docs/structs#functions-for-any-type) does something that the type of this call does not allow. The help says where, and what.

```zeus E0213
struct Item
  price: Float
end

def largest<T>(xs: T[]) -> T
  best = xs[0]
  for x in xs
    best = x if x > best
  end
  best
end

print(largest([Item.new(2.5)]).price)
```

```error
error[E0213]: `largest` does not work with `T` = Item
  --> main.zs:13:7
   |
13 | print(largest([Item.new(2.5)]).price)
   |       ^^^^^^^^^^^^^^^^^^^^^^^^
   = help: at main.zs:8, `>` does not go with Item and Item
```

Here, give the function a block that says what to compare, or call it with an array of numbers. The same code reports a `<T>` that no parameter uses, a function that calls itself with a new type each time, and a value that does not tell its type:

```zeus E0213
struct Stack<T>
  items: T[]
end

s = Stack.new([])
```

```error
error[E0213]: nothing tells here what `T` is in `Stack`
 --> main.zs:5:5
  |
5 | s = Stack.new([])
  |     ^^^^^^^^^^^^^
  = help: write `Stack<Int>.new(…)`, with the type it has
```

### E0214: a turn that another one could disturb

The turns of a [parallel loop](/docs/cores) run at the same time, so one cannot change what another one uses.

```zeus E0214
xs = [3, 1, 2]
sum = 0
parallel for i in 0...xs.length
  sum += xs[i]
  print(sum)
end
```

```error
error[E0214]: a turn cannot read `sum`: the others are changing it at the same time
 --> main.zs:5:9
  |
5 |   print(sum)
  |         ^^^
  = help: read it after the loop
```

A loop can [add up](/docs/cores#totals), and nothing more. For another way to put the results together, give each turn its own element, and use the array after the loop:

```zeus run
words = ["a", "bc", "def"]
sizes = Array.new(words.length, 0)
parallel for i in 0...words.length
  sizes[i] = words[i].length
end
print(sizes)
```

```output
[1, 2, 3]
```

A turn that reads the neighbours of the element it writes needs a second array: read one, write the other.

```zeus E0214
xs = [3, 1, 2]
parallel for i in 1...xs.length
  xs[i] = xs[i - 1]
end
```

A function called by a turn cannot change an array of the outside either. Let it return the value.

```zeus E0214
def fill(xs: Int[], i: Int)
  xs[i] = i * i
end

xs = [3, 1, 2]
parallel for i in 0...xs.length
  fill(xs, i)
end
```

### E0215: a value that may be nil

An `Int?` can be [absent](/docs/tests#values-that-can-be-absent), so its value is only for the code that comes after a test.

```zeus E0215
ages = {"ada": 36}
age = ages.get("bob")
print(age + 1)
```

```error
error[E0215]: `age` may be nil here
 --> main.zs:3:7
  |
3 | print(age + 1)
  |       ^^^
  = help: test it first, as in `if age != nil`, or say what replaces nil: `(age ?? …)`
```

```zeus run
ages = {"ada": 36}
age = ages.get("bob")
print(age + 1) if age != nil
print((age ?? 17) + 1)
```

```output
18
```

A test is forgotten when a loop or a block can assign the variable again. The same code reports `nil` given where a type does not accept it, and a test on a value that is never `nil`.

### E0216: a `match` that forgets a case

A [`match`](/docs/structs#enums) says what to do with each value. This one would do nothing with `Light.Orange`.

```zeus E0216
enum Light
  Red
  Green
  Orange
end

light = Light.Red
match light
  Light.Red => print("stop"),
  Light.Green => print("go"),
end
```

```error
error[E0216]: this `match` forgets `Light.Orange`
 --> main.zs:8:1
  |
8 | match light
  | ^^^^^^^^^^^
  = help: add an arm, `Light.Orange => …`, or `_ => …` for all the others
```

The names of the variants are better than `_`: when the enum gets a new one, the compiler shows each `match` that has to change. The same code reports an arm that never runs because the ones above it take all its values, and a name in an arm with several patterns, `Light.Red | other => …`, which would not always have a value.

### E0217: what the graphics card does not have

A [`gpu for`](/docs/graphics-card) can run on a graphics card, which computes on 32 bits. Here `i * 0.5` is a `Float`, of 64.

```zeus E0217
let xs: Float32[] = Array.new(4, 0)
gpu for i in 0...xs.length
  xs[i] = (i * 0.5).to_f32
end
```

```error
error[E0217]: the graphics card has no `Float`
 --> main.zs:3:11
  |
3 |   xs[i] = (i * 0.5).to_f32
  |           ^^^^^^^^^
  = help: it computes on 32 bits: make each number a `Float32` first, as in `i.to_f32 * 0.5`
```

```zeus run
let xs: Float32[] = Array.new(4, 0)
gpu for i in 0...xs.length
  xs[i] = i.to_f32 * 0.5
end
print(xs)
```

```output
[0, 0.5, 1, 1.5]
```

An array of structs is refused as well. Use one array for each field:

```zeus run
let powers: Float32[] = [8, 6]
let heights: Float32[] = [2, 1]
let seen: Float32[] = Array.new(2, 0)
gpu for i in 0...seen.length
  seen[i] = powers[i] / (heights[i] * heights[i])
end
print(seen)
```

```output
[2, 6]
```

A turn that builds a text or an array, that calls a function which calls itself, or that has a `try`, needs the cores: write `parallel for`.

### E0218: a side effect in a `pure` function

A function marked `pure` cannot print, read or change the system (`File`, `clock()`, `Math.random`), use `keep` state, call C (`extern`), or change a parameter or field it receives, even through another function it calls. A block passed to a `pure` function counts its own side effects for the caller that wrote it.

```zeus E0218
pure def twice(x: Int) -> Int
  print(x)
  x * 2
end
```

```error
error[E0218]: `twice` is marked `pure`, but it prints
 --> main.zs:1:1
  |
1 | pure def twice(x: Int) -> Int
  | ^^^^^^^^^^^^^^^^^^^^^^^^^^^^^
  = help: remove `pure`, or move the side effect to its caller
```

Move the call to `print` to the caller so the function only computes the result.

```zeus run
pure def twice(x: Int) -> Int
  x * 2
end

print(twice(21))
```

```output
42
```

## Flow

### E0205: a function or a block that can end without a result

```zeus E0205
def sign(n: Int) -> Int
  if n > 0
    1
  elsif n < 0
    -1
  end
end
```

Add an `else`, or a last line with the value. It is the same for `x = if …` and `x = case …`.

### E0206: `break`, `next` or `return` in the wrong place

`break` and `next` belong in a loop, `return` in a function. A turn of a parallel loop has only `next`. A [`finally`](/docs/tests#errors) has none of them, because leaving it would lose the error that brought there. A `return` in a block is refused, because in Soli it leaves only the block: use `for`. A block that gives a value, such as the one of `map`, has no `next` or `break` either: use `if` and `else`.

```zeus E0206
break
```

### E0208: a value that is never used

It is often the result of a function that forgot to declare one.

```zeus E0208
def add(a: Int, b: Int)
  a + b
end
```

## Memory

[Memory](/docs/memory#what-the-compiler-refuses) explains both rules and how to satisfy them.

### E0301: a value that outlives its arena

```zeus E0301
let kept: String = ""
arena
  kept = "n=#{1 + 1}"
end
```

A call has an arena too, so what it makes cannot stay in what the library [keeps](/docs/memory#what-a-library-keeps).

### E0302: an array that would hold something freed before it

```zeus E0302
let names: String[] = []
arena
  names.push("n=#{1}")
end
```

A call has this error when the function, or one that it calls, [puts something new in an array it is given](/docs/memory#an-array-cannot-hold-something-that-dies-before-it).

## Errors of a running program

A running program checks what the compiler cannot know. Unless a [`try`](/docs/tests#errors) catches the error, it stops with a message, the place in the source, and exit code 1. In a library, the call returns the same message instead.

```zeus stops
xs = [1, 2]
i = 5
print(xs[i])
```

```error
error: index 5 is out of bounds (length 2)
  --> main.zs:3:10
```

| Message | Cause |
|---|---|
| `index 5 is out of bounds (length 2)` | an array or string index below 0 or past the end |
| `integer overflow: the result does not fit in an Int` | an operation on integers, unless built with `--wrap` |
| `division by zero` | `/` or `%` on integers |
| `` `pop` on an empty array `` | |
| `the key "bob" is not in the hash` | `h[key]`; `h.get(key, other)` gives another value instead |
| `a key was added to the hash during a loop over it` | `each` or `for` |
| `an array cannot have a negative length` | `Array.new` with a negative size |
| `` `dot` needs two arrays of the same length, … `` | `dot` |
| `this hash is too large` | more than two billion keys |
| `this array is too large` | `Array.new` with an impossible size |
| `too many nested calls: …` | a function that calls itself without end, or too deeply for the stack |
| `assertion failed` | `assert` |
| your own text | `throw` |
| `out of memory` | the system has none left |
