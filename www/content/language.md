# Language

The syntax is Soli's. This page describes what Zeus accepts, and [ends with the differences](#differences-from-soli). The [specification](/docs/specification) has the exact rules, the grammar and the list of all the functions.

## Types

| Type | Holds | Example |
|---|---|---|
| `Int` | a signed integer of 64 bits | `42`, `1_000`, `0xff`, `0b101` |
| `Float` | a number of 64 bits, IEEE 754 | `2.5`, `1.5e-7` |
| `Float32` | the same in 32 bits, about 7 digits | `2.5.to_f32` |
| `Bool` | `true` or `false` | `n > 0` |
| `Byte` | an integer from 0 to 255 | `65.to_byte` |
| `Int8`, `Int16`, `Int32`, `Float16` | [numbers that take less room](#compact-numbers) | `n.to_i32` |
| `Float32x8`, `Floatx4` | [several floats at once](#vectors) | `Floatx4.new(0)` |
| `String` | UTF-8 text that cannot change | `"n = #{n}"` |
| `T[]` | an array of `T`, which can itself be an array | `[1, 2]`, `[[1], [2]]` |
| a struct | named fields | `Point.new(1.0, 2.0)` |
| `T?` | a `T`, or [`nil`](#values-that-can-be-absent) | `let age: Int? = nil` |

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

Functions can be defined in any order and call each other. A call always has parentheses, even without arguments. A name can end with `?`, as in `def even?(n: Int) -> Bool`. A function can also receive a [block](#in-your-own-functions), or work [for any type](#functions-for-any-type).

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

`case` compares one value with several, or with ranges. An `if`, a `case` or a [`match`](#enums) can also give a value: the last expression of the way it takes.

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

Every way has to give a value of the same type, or to leave with `return`, `next`, `break` or `throw`. A [`try`](#errors) can give a value too. `case` alone, without a value after it, runs the first `when` whose condition is true.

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

## Structs

```zeus run
struct Point
  x: Float
  y: Float
end

a = Point.new(1.0, 2.0)
b = Point.new(x: 3.0, y: 4.0)
moved = a.with(x: 10.0)
b.y += 1.0
copy = b
copy.x = 0.0
print(a.x, moved.x, moved.y)
print(b.x, b.y, copy.x)
```

```output
1 10 2
3 5 0
```

A struct is a value: assigning it or passing it copies its fields. An array of structs holds the fields side by side in memory, and `points[i].x = 1.0` changes them in place.

A function that changed a field of its parameter would change its own copy, and the caller would see nothing. The compiler refuses it: write a [method](#methods), which changes the value it is called on, or give the new value back, as in `p.with(x: 1.0)`.

A struct cannot contain itself. Keep an index into an array instead.

## Methods

A `def` inside a struct is a method. `@x` is the field `x` of the value it runs on, and `self` is the whole value.

```zeus run
struct Particle
  x: Float
  speed: Float

  def energy -> Float
    @speed * @speed / 2.0
  end

  def advance(dt: Float)
    @x += @speed * dt
  end

  def bounce(wall: Float) -> Bool
    return false if @x < wall

    @speed = 0.0 - @speed
    true
  end
end

p = Particle.new(x: 0.0, speed: 3.0)
p.advance(2.0)
print(p.x, p.energy, p.bounce(5.0), p.speed)

all = [p, p]
all[1].advance(1.0)
print(all[0].x, all[1].x)
```

```output
6 4.5 true -3
6 3
```

- A method that assigns `@x` changes the value it is called on: a variable, a field of one, or an element of an array or of a hash. The compiler refuses it on a value that nothing keeps, such as `Particle.new(0.0, 1.0).advance(1.0)`, and on the variable of a `for` loop, which is a copy.
- Inside a method, `@other(…)` calls another one of the same struct.
- A method without arguments is called without parentheses, as in Soli.
- A method whose name starts with `_` is private to its file.
- A method can take a [block](#blocks), or have [types that a call decides](#functions-for-any-type).
- `self` cannot be replaced: assign its fields.

There is no inheritance and there are no hidden calls: `p.advance(2.0)` is a call to one function, which the compiler knows, and costs what the same lines written in the loop would. A method works on a copy of the fields, and those it changes are written back when it ends.

## Enums

An enum is a type whose values each have one of several shapes, its variants. A variant can hold values of its own. `match` finds which one it is, and names what it holds.

```zeus run
enum Shape
  Circle(radius: Float)
  Rect(width: Float, height: Float)
  Empty

  def area -> Float
    match self
      Shape.Circle(r) => 3.0 * r * r,
      Shape.Rect(w, h) => w * h,
      Shape.Empty => 0.0,
    end
  end
end

shapes = [Shape.Circle(2.0), Shape.Rect(width: 2.0, height: 3.0), Shape.Empty]
for s in shapes
  print(s.variant, s.area)
end
print(shapes[0] == Shape.Circle(2.0))

age = {"ada": 36}.get("bob")
print(match age
  nil => "unknown",
  0 => "newborn",
  n if n < 18 => "minor",
  n => "#{n} years old",
end)
```

```output
Circle 12
Rect 6
Empty 0
true
unknown
```

A `match` tries its arms in order and runs the first that fits. The compiler refuses one that forgets a case, and an arm that can never run: [E0216](/docs/errors#e0216). So when a variant is added to an enum, `zeus check` lists the places to complete.

| Pattern | Takes |
|---|---|
| `Shape.Rect(w, h)` | this variant, and names what it holds. A pattern can stand for each value: `Shape.Rect(0.0, h)` |
| `Shape.Rect` | this variant, whatever it holds |
| `3`, `-1.5`, `"text"`, `true` | this value |
| `nil` | `nil`. The arms after it have the value itself |
| `n` | everything, with a name |
| `_` | everything |

- Several patterns can share an arm: `0 | 7 => "end"`, or `Shape.Circle | Shape.Empty => …`. They name nothing, since the value could be any of them.
- After a pattern, `if` adds a condition: `n if n < 18 => …`. An arm with one does not count for the cases that are covered.
- An arm runs one statement, on its line or on the next one. For several, write `=> begin`, the lines, and `end`.
- A name in a pattern is a new variable, a copy that cannot be assigned. It cannot be a name that exists already: to compare with a variable, write `n if n == x`.
- `==` compares two values of an enum, or of a struct, with all that they hold.
- An enum cannot hold itself, since it would have no size, but it can hold an array of itself: `Node(parts: Tree[])`.
- An enum is as large as its variants need when they share the space of the values that have the same type, plus one byte. Nothing is allocated, and a `match` costs what a `switch` costs in C.

## Arrays

```zeus run
let xs: Int[] = [5, 3]
xs.push(9)
swap(xs, 0, 1)
grid = Array.new(3, 0.5)
print(xs[0], xs[-1], xs.length, grid.length)
print(xs.pop, xs.length)

same = xs
same[0] = 100
print(xs[0])
```

```output
3 9 3 3
9 2
100
```

| Expression | Gives |
|---|---|
| `Array.new(n, value)` | `n` times the same value |
| `xs[i]` | an element; stops the program when `i` is out of bounds |
| `xs[-1]` | an element from the end, for a literal only |
| `xs.length`, `len(xs)` | the number of elements |
| `xs.push(x)` | adds at the end |
| `xs.push_copy(text)` | adds a copy of a string, made [where the array lives](/docs/memory) |
| `xs.pop` | removes the last element and returns it |
| `swap(xs, i, j)` | exchanges two elements |
| `xs.empty?`, `xs.clear` | whether there is no element; removes them all |
| `xs.first`, `xs.last` | the element at this end, or [`nil`](#values-that-can-be-absent) when there is none |
| `xs.min`, `xs.max` | the smallest or the largest, or `nil` |
| `[a, b].min` | the smallest of values that the program writes: no array is made, and it is never `nil` |
| `xs.includes?(x)`, `xs.index_of(x)`, `xs.count(x)` | whether `x` is there, its first place or `-1`, how many there are |
| `xs.take(n)`, `xs.drop(n)`, `xs.slice(from, to)` | a new array with the `n` first elements, with the others, with those from `from` until before `to`. `sum`, `dot`, `min` and `max` right after a `slice` copy nothing |
| `xs.reverse`, `xs + ys` | a new array, from the last to the first; with the elements of both |
| `xs.join(", ")` | one text with all the elements |
| `xs.sum` | the sum of an array of numbers: a `Float` for floats, an `Int` for integers |
| `a.dot(b)` | the sum of the products, element by element; both arrays have the same length |
| `bytes.to_s` | the text of a `Byte[]` |

`sum` and `dot` are several times faster than a loop, because they add many floats at the same time. The order of the additions is not that of a loop, so the last digits of a result may differ. That order is always the same: every machine gives the same result.

An array is shared, not copied: two variables can name the same one, and a function that receives an array changes the caller's.

## Blocks

A block is a piece of code given to a method or a function. It is written as in Soli: `{ |x| … }`, `do |x| … end` or `fn(x) …`.

```zeus run
prices = [12.5, 3.0, 8.0]
cheap = prices.filter { |p| p < 10.0 }
total = prices.reduce(fn(sum, p) sum + p, 0)
print(cheap.length, total, prices.any? { |p| p > 12.0 })

labels = prices.sort.map do |p|
  if p < 5.0
    "low"
  else
    "high"
  end
end
labels.each_with_index { |label, i| print(i, label) }
```

```output
2 23.5 true
0 low
1 high
2 high
```

| Method | Gives |
|---|---|
| `xs.each { \|x\| … }` | nothing: it runs the block for each element |
| `xs.each_with_index { \|x, i\| … }` | nothing: the same, with the index |
| `xs.map { \|x\| … }` | an array of what the block gives |
| `xs.filter { \|x\| … }`, `xs.select` | an array of the elements for which the block gives `true` |
| `xs.reduce(fn(acc, x) …, start)` | one value, built from `start` and each element in turn |
| `xs.find { \|x\| … }` | the first element for which the block gives `true`, or [`nil`](#values-that-can-be-absent) |
| `xs.any? { \|x\| … }`, `xs.all?` | whether the block gives `true` for one element, or for all |
| `xs.count { \|x\| … }` | for how many elements the block gives `true` |
| `xs.sort` | a sorted copy, for numbers, `Bool` and strings |
| `xs.sort_by { \|x\| … }` | a copy in the order of what the block gives: a number, a `Bool` or a string |

- The last expression of a block is its value, and every path must end with one. A block uses and changes the variables around it.
- Instead of a block, give the name of a function: `xs.map(double)`.
- Elements that compare equal keep their order. Strings are compared byte by byte, and what is not a number comes last.
- Elements added during a call are not visited.
- A block costs nothing: `map` and the others run as fast as the loop that does the same work.

### In your own functions

A parameter of type `Fn(…) -> …` receives a block, and the function calls it by its name. Write `Void` when the block gives nothing.

```zeus run
def smallest(from: Int, to: Int, ok: Fn(Int) -> Bool) -> Int
  for i in from..to
    return i if ok(i)
  end
  -1
end

def pairs(n: Int, visit: Fn(Int, Int) -> Void)
  for i in 0...n
    for j in i + 1...n
      visit(i, j)
    end
  end
end

print(smallest(1, 100) { |n| n * n > 50 })
seen = 0
pairs(4) do |i, j|
  seen += i * j
end
print(seen)
```

```output
8
11
```

A block goes from a function to the functions it calls, and nowhere else: a variable, an array or a struct cannot hold one, and `export def` cannot receive one.

## Functions for any type

`<T>` after the name of a function stands for a type that each call decides. It is written as in Soli.

```zeus run
def largest<T>(xs: T[]) -> T
  best = xs[0]
  for x in xs
    best = x if x > best
  end
  best
end

def group<T, K>(xs: T[], key: Fn(T) -> K) -> K[]
  let keys: K[] = []
  for x in xs
    k = key(x)
    keys.push(k) unless keys.any? { |other| other == k }
  end
  keys
end

print(largest([3, 9, 2]), largest(["fig", "pear"]))
print(group([1, 2, 3, 4]) { |n| n % 2 == 0 }.length)
```

```output
9 pear
2
```

- A call never names the type: Zeus finds it in the arguments, or in what a block gives. So each type has to appear in a parameter.
- Zeus compiles one version of the function for each type, as fast as if you had written it for that type.
- The body can do anything with a `T`. If a type does not allow it, the error is [at the call](/docs/errors#e0213).
- An `export def` has only one version, so it writes its types.

### Structs and enums for any type

A struct can leave types open too, and its methods use them:

```zeus run
struct Stack<T>
  items: T[]

  def push(x: T)
    @items.push(x)
  end

  def pop -> T?
    if @items.empty?
      nil
    else
      @items.pop
    end
  end
end

enum Result<T>
  Ok(value: T)
  Failed(why: String)
end

def parse(text: String) -> Result<Int>
  try
    Result.Ok(int(text))
  catch e
    Result.Failed("#{text} is not a number")
  end
end

numbers = Stack.new([1, 2])
numbers.push(3)
print(numbers.pop ?? 0, numbers.items.length)

let names: Stack<String> = Stack.new([])
names.push("Ada")
print(names.items.join(", "))

for text in ["12", "pear"]
  match parse(text)
    Result.Ok(n) => print(n * 2)
    Result.Failed(why) => print(why)
  end
end
```

```output
3 2
Ada
24
pear is not a number
```

- A type names what it holds: `Stack<Int>`, `Pair<String, Float>[]`, `Hash<String, Stack<Int>>`.
- `Stack.new` finds the types in its values, or in the type that is needed there. When neither tells, write `Stack<Int>.new([])`.
- Each `Stack<Int>` or `Stack<String>` is a struct of its own, as if you had written it by hand: a `Stack<Byte>` takes one byte for each element.

## Hashes

```zeus run
let ages: Hash<String, Int> = {"ada": 36}
ages["alan"] = 41
ages["ada"] += 1
ages.each do |name, age|
  print("#{name} is #{age}")
end
print(ages.get("bob", 0), ages.has_key("bob"), ages.length)
```

```output
ada is 37
alan is 41
0 false 2
```

A key is an `Int` or a `String`, and a value has any type. The pairs stay in the order in which their keys were added. In a literal, `"a": 1` and `"a" => 1` mean the same.

| Expression | Gives |
|---|---|
| `h[k]` | the value of a key; stops the program when the key is missing |
| `h[k] = v` | adds the key, or replaces its value |
| `h.get(k)` | the value of a key, or [`nil`](#values-that-can-be-absent) when it is missing |
| `h.get(k, other)` | the value of a key, or `other` when it is missing |
| `h.has_key(k)` | is the key there? |
| `h.delete(k)` | removes the key, if it is there |
| `h.keys`, `h.values` | a new array of the keys, or of the values |
| `h.length`, `len(h)` | the number of keys |

`h.each do |key, value|` goes over the pairs, and `for key in h` over the keys. A loop can delete keys and change values, but the program stops if it adds a key. `break` and `next` work in the [block](#blocks); to `return` from inside, use `for`.

A hash is shared like an array. It copies a text that would not live as long as itself, so a word cut out in an [arena](/docs/memory) can be a key of a hash made before it.

## Values that can be absent

An `Int?` is an `Int` or `nil`. Any type can be followed by a `?`, and no other type accepts `nil`.

```zeus run
struct Person
  name: String
  age: Int?
end

def oldest(people: Person[]) -> Int?
  let best: Int? = nil
  for p in people
    age = p.age
    next if age == nil

    best = age if best == nil or age > best
  end
  best
end

people = [Person.new(name: "Ada", age: 36), Person.new(name: "Alan")]
age = oldest(people)
if age != nil
  print("the oldest is #{age}, and next year #{age + 1}")
end
print(oldest([]) ?? 0)

found = people.find { |p| p.name == "Bob" }
print(found == nil)
```

```output
the oldest is 36, and next year 37
0
true
```

The compiler refuses to use an `Int?` as an `Int` before a test: [E0215](/docs/errors#e0215). It follows the tests, and knows that the value is there:

- inside `if x != nil`, and after `return 0 if x == nil`, or `next`, `break` or `throw` in place of `return`
- on the right of `and` in `x != nil and x > 3`, and of `or` in `x == nil or x > 3`
- after an assignment such as `x = 3`

It knows it of variables only. Give a name to a field or to an element, then test the name, as `age` in the example.

| Expression | Gives |
|---|---|
| `x == nil`, `x.nil?`, `x != nil` | is it there? |
| `x ?? other` | the value, or `other` in place of `nil` |
| `x ?? throw "…"` | the value, or an error in place of `nil` |
| `x ??= other` | assigns `other` when `x` is `nil` |
| `x == 3` | `false` when `x` is `nil`: no test is needed to compare |

`??` goes last: `n + x ?? 0` is `(n + x) ?? 0`, so write `n + (x ?? 0)`.

`Struct.new` can leave out a field whose type accepts `nil`. `Int?[]` is an array whose elements may be `nil`, and `Int[]?` an array that may be absent. An `Int?` takes 16 bytes, and cannot cross to C.

## Errors

`throw` stops what is running with a text, and `try` runs lines that may stop. The words are those of Soli.

```zeus run
def half(n: Int) -> Int
  throw "#{n} is odd" if n % 2 == 1

  n / 2
end

for n in [8, 7]
  try
    print(half(n))
  catch e
    print("no: #{e}")
  finally
    print("done with #{n}")
  end
end

# A value, whatever happens.
size = try
  half(5)
catch
  0
end
print(size, half(9) rescue 1)
```

```output
4
done with 8
no: 7 is odd
done with 7
0 1
```

- `catch e` runs after an error, and `e` is its text, a `String`. `catch` alone does not keep it. There is one `catch`, for every error.
- `finally` runs in any case: after the last line, after an error, and when a `return`, a `break` or a `next` leaves the `try`. It cannot leave by itself.
- `a rescue b` gives `b` when `a` fails. It goes last on its line: `1 + half(3) rescue 0` gives `0`. `save(x) rescue nil` ignores an error.
- `throw e` in a `catch` sends the error further.

A `try` also stops the [errors that Zeus finds](/docs/errors#errors-of-a-running-program), such as an index out of bounds, a division by zero or a recursion without end. Their text says where they come from, because they are often mistakes in the program:

```zeus run
xs = [1, 2]
i = 5
try
  print(xs[i])
catch e
  print(e)
end
```

```output
index 5 is out of bounds (length 2) at main.zs:4:12
```

What was done before the error stays done: an array keeps what was written in it, and a variable its value. There are two exceptions. A method that fails changes nothing in its struct, because the changes arrive when it ends. After an error in a `parallel for`, nobody knows which elements the turns after it had time to write.

A `try` costs about 8 ns, and an error that it catches 20 to 40 ns more. In WebAssembly it is 60 ns, and 500.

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

## Strings

```zeus run
name = "Zoé"
print(name.length, name.bytesize)
print(name.byte(0), name.byteslice(0, 2))
print("a" + "b" == "ab", "a" < "b")
bytes = name.bytes
bytes[0] = 65
print(bytes.to_s)
```

```output
3 4
90 Zo
true true
Aoé
```

| Expression | Gives |
|---|---|
| `"n = #{n}"` | text with values in it |
| `a + b`, `a * 3` | both texts, one after the other; the same one three times |
| `==`, `!=`, `<`, `<=`, `>`, `>=` | comparison, byte by byte |
| `s.length` | the number of characters; it reads the whole string |
| `s.empty?` | whether there is nothing in it |
| `s.bytesize` | the number of bytes, known at once |
| `s.byte(i)` | one byte, as an `Int` |
| `s.byteslice(start, count)` | part of the string, by bytes |
| `s.bytes` | a new `Byte[]` with its contents |

The escapes are `\n`, `\t`, `\r`, `\0`, `\"`, `\\`, `\#` and `\u{e9}`, for the character with this number.

### Cutting and searching

```zeus run
order = "  2 apples, 3 pears, 1 melon\n"
total = 0
for part in order.trim.split(", ")
  words = part.split(" ")
  total += int(words[0])
end
print(total, order.includes?("pears"), order.count(","), order.index_of("3"))

accents = 0
for c in "déjà vu"
  accents += 1 if c.bytesize > 1
end
print(accents, "déjà".substring(1, 3), "report.csv".delete_suffix(".csv"))
```

```output
6 true 2 12
2 éj report
```

| Expression | Gives |
|---|---|
| `s.split(",")` | a `String[]` of what is between the commas; at each space without an argument |
| `s.lines` | a `String[]` of the lines, without what ends them |
| `s.chars` | a `String[]` of the characters |
| `for c in s` | a loop over the characters, which makes no array |
| `s.substring(from, to)` | the characters from `from` until before `to`, or until the end without it; `s.substring(-3)` is the last three |
| `s.trim`, `s.lstrip`, `s.rstrip` | the text without the spaces around it, on the left, on the right |
| `s.delete_prefix(p)`, `s.delete_suffix(p)` | the text without this start or this end, if it has it |
| `s.index_of(t)` | the place of `t`, counted in characters, or `-1` |
| `s.count(t)` | how many times `t` is in it |
| `s.includes?(t)`, `s.starts_with?(t)`, `s.ends_with?(t)` | a `Bool` |

All those that give a part of a text do not copy it: they point into it, so cutting a file of 15 MB into its million and a half fields takes 4 ms. A part then lives [as long as the text](/docs/memory) it comes from.

### New texts

```zeus run
print("total".upcase.rpad(10, ".") + "42".lpad(5, "."))
print("a-b-c".replace("-", " + "), "=" * 10)
print(["x", "y"].join(", "), [1, 2, 3].join("/"), "stressed".reverse)
```

```output
TOTAL........42
a + b + c ==========
x, y 1/2/3 desserts
```

`upcase`, `downcase` and `capitalize` know the letters of all alphabets. `lpad` and `rpad` fill with spaces, or with the character that they are given. To build a long text, push its parts to a `String[]` and use `join`: each `+` copies the whole text.

`"é".ord` is the number of a character, 233, and `233.chr` is the character.

### Numbers in a text

```zeus run
print("42".to_i, "4.5 ".to_f, "ff".to_i(16), "nothing".to_i)
print(int("42"), float("1e3"))
size = int("12 cm") rescue 0
print(size)
```

```output
42 4.5 255 0
42 1000
0
```

`int(s)` and `float(s)` read a number, and [fail](#errors) if the text is anything else. `s.to_i` and `s.to_f` never fail: they ignore the spaces around, accept a comma for the point, and give 0 when they find no number. The `Float` is always the nearest one to what is written.

A loop over bytes uses `bytesize`, `byte` and `byteslice`: they take constant time, where `length`, `substring` and `index_of` count characters.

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

## Files, input and arguments

```zeus run
File.write("prices.csv", "pear,3\napple,12\nfig\n")
total = 0
for line in File.lines("prices.csv")
  fields = line.split(",")
  if fields.length == 2
    total += int(fields[1])
  end
end
print(total, File.exists("prices.csv"))

path = System.argv.first ?? "nothing.csv"
try
  print(File.read(path).length)
catch e
  print(e)
end
```

```output
15 true
cannot read 'nothing.csv': No such file or directory at main.zs:13:9
```

| Expression | Does |
|---|---|
| `File.read(path)` | gives all of a file, as one text |
| `File.read_part(path, from, count)` | gives `count` bytes after the first `from`, or fewer at the end of the file |
| `File.lines(path)` | gives its lines, as a `String[]` |
| `File.write(path, s)`, `File.append(path, s)` | writes a text or a `Byte[]`: in place of what was there, or after it |
| `File.exists(path)`, `File.is_file(path)`, `File.is_dir(path)` | a `Bool`, and never fails |
| `File.size(path)` | the number of bytes |
| `File.glob("*.csv")` | the names that match, in order, as a `String[]` |
| `File.copy(path, to)`, `File.rename(path, to)`, `File.delete(path)` | what they say |
| `mkdir_p(path)` | makes a folder, and those above it when they are missing |
| `input()`, `input("Name? ")` | one line of the input, or `nil` when there is no more |
| `System.argv` | the arguments of the program, as a `String[]` |
| `getenv(name)`, `hasenv(name)` | a variable of the environment, or `nil`; whether it is there |
| `exit(code)` | ends the program at once, and leaves `finally` out |

What cannot be done is an [error](#errors) that says why. `File.read("/dev/stdin")` reads all the input that `input` has not read.

A file is any bytes: `File.read(path).bytes` gives them, and a text that is not UTF-8 stays as it is. Reading 32 MB of numbers, one on each line, and adding them takes 55 ms.

A large file of numbers, such as the weights of a model, has them as they are in memory, without text. `xs.to_bytes` gives the bytes of an array, and `Float32.from_bytes(bytes)` the numbers of these bytes. `Float`, `Float16`, `Int`, `Int8`, `Int16` and `Int32` have it too:

```zeus run
let weights: Float32[] = [0.5, -1.0, 2.0]
File.write("weights.bin", weights.to_bytes)
bytes = File.read("weights.bin").bytes
print(bytes.length, Float32.from_bytes(bytes))
print(Float32.from_bytes(bytes.slice(4, 8)))
```

```output
12 [0.5, -1, 2]
[-1]
```

The low byte of a number comes first, as in the files of nearly all programs.

`File.read` holds the whole file in memory. To go through a large one, read it by parts, each in its [arena](/docs/memory): `File.read_part("weights.bin", 4, 8)` gives the bytes of the last two numbers above.

Files, input and arguments need a system around the program, so [WebAssembly](/docs/browser) has none of them. A library can read and write files; its `System.argv` is empty and `exit` is an error there.

## JSON

`JSON.parse` reads a text straight into the type that is needed, and `JSON.stringify` writes any value.

```zeus run
struct User
  name: String
  age: Int
  mail: String?
end

text = "[{\"name\": \"Ada\", \"age\": 36, \"id\": 7}, {\"name\": \"Bob\", \"age\": 41, \"mail\": \"bob@example.org\"}]"
let users: User[] = JSON.parse(text)
for u in users
  print(u.name, u.age, u.mail ?? "no mail")
end
print(JSON.stringify(users))
```

```output
Ada 36 no mail
Bob 41 bob@example.org
[{"name":"Ada","age":36,"mail":null},{"name":"Bob","age":41,"mail":"bob@example.org"}]
```

The type can come from a `let`, as here, from the parameter or the field that takes the value, or from what the function returns.

| Type | In JSON |
|---|---|
| a struct | an object. The fields can come in any order, and those that it does not have are left out |
| `T?` | `null`. A field that is not there is `nil` too |
| `T[]` | an array |
| `Hash<String, V>`, `Hash<Int, V>` | an object |
| an enum | `"Empty"` for a variant without values, `{"Circle":{"radius":2.0}}` for one that has some |
| `Int` and the other whole numbers | a number without a point or an exponent |
| `Float`, `Float32`, `Float16` | a number, or `null` for `nan` and `inf`, which JSON does not have |
| `Bool`, `String` | the same |

An `Int` keeps its 64 bits. What does not go is an [error](#errors) that says where:

```zeus run
struct Item
  name: String
  count: Byte
end

struct Order
  items: Item[]
end

def order(text: String)
  try
    let o: Order = JSON.parse(text)
    print(o.items.length)
  catch e
    print(e)
  end
end

order("{\"items\": [{\"name\": \"pear\", \"count\": 300}]}")
order("{\"items\": [{\"name\": \"pear\"}]}")
order("{\"items\": [}")
```

```output
JSON: items[0].count is 300, which does not fit in a Byte at main.zs:12:20
JSON: items[0] has no "count" at main.zs:12:20
JSON, line 1, column 12: a value is needed here at main.zs:12:20
```

Without a type, the value is a `Json`. It is an enum of the language, to read in a `match`:

```zeus run
def names(j: Json) -> String[]
  match j
    Json.Hash(pairs) => pairs.keys
    Json.Array(items) => ["#{items.length} items"]
    Json.Null | Json.Bool(_) | Json.Int(_) | Json.Float(_) | Json.String(_) => []
  end
end

any = JSON.parse("{\"id\": 7, \"tags\": [\"a\", 2.5, null]}")
print(names(any))
print(any)
print(JSON.stringify(Json.Array([Json.Int(1), Json.Null])))
```

```output
[id, tags]
Json.Hash({"id": Json.Int(7), "tags": Json.Array([Json.String("a"), Json.Float(2.5), Json.Null])})
[1,null]
```

A field can be a `Json` too, for the part of a text whose shape can change.

A text that is read shares its memory with the whole one, as [a part of it](#cutting-and-searching) does, unless it has escapes such as `\n`. Reading 30 MB of objects into an array of structs takes 35 ms, and writing them 25.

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

## Several cores

`parallel for` runs the turns of a loop on all the cores of the machine:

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

### Rows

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

### Totals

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

## The graphics card

`gpu for` gives the turns to the graphics card, which runs thousands of them at the same time:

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

It follows the rules of `parallel for`: a turn writes its own element or its row, and can add to a [total](#totals). The answer is the same too, except the last digits of a `Float32`, and what a card makes of an infinity or a `nan`.

A program or a library reaches the card through Vulkan on Linux and Windows, where the driver of the card brings it, and [a page](/docs/browser#the-graphics-card) through WebGPU. Without a card, and in a program on macOS, `gpu for` runs on all the cores, as `parallel for` does. So a program is written once, and tested without a card.

A card is made for simple turns, all alike. In one, the compiler accepts:

- `Float32`, `Bool`, `Int` and the [compact numbers](#compact-numbers), and structs of them made by the turn. There is no `Float`: write `i.to_f32 * 0.5`, or give a type to the variable.
- What is outside of the loop: these numbers, structs of them, and arrays of these numbers by the name of a variable. A turn makes no array, text or hash.
- `if`, `while`, `for`, and calls of functions that follow the same rules. A function that calls itself is refused, and so is a `try`.
- `sqrt`, `abs`, `floor`, `ceil`, `round`, `pow`, `min`, `max`, and the functions of `Math` but `cbrt`.

[E0217](/docs/errors#e0217) shows what to write instead of the rest.

An `Int` has 32 bits on the card. When a number needs more, when an index is wrong, when a turn fails or when a `while` turns more than 20 million times, the card gives the loop back, and the cores run it from its start. You get the right number, or the error with its place. It only costs time, so a loop with large numbers is better with `parallel for`.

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

The card does best with many turns. When the turn is a loop itself, as in a product of matrices written with [a row](#rows) for each turn, the compiler looks at the columns too. If they do not need each other, the card runs rows and columns together, and reads once what several of them share:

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

To start a loop there and wait for it takes about 0.05 ms in a program and 0.2 in a browser, and the first trip of an array more. A loop that the cores do in less stays faster with `parallel for`.

A program with many loops in a row does not wait for each one. When nothing in a loop can fail but an index at one of its ends, the cores look at these ends first, then the program sends the loop to the card and goes on. The next one takes about 0.01 ms to leave. The program waits when it reads an array that a loop has written. For this, keep to `Float32` numbers, to indexes that are sums and products of the counters, and to inner loops whose ends are not in an array. Read the arrays in the loop itself, and not in a function that it calls.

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

In a library, an array of Soli, Python or C goes to the card and returns at each call: put the loop on the steps inside the function. One thread has the card at a time, and the calls of the others use the cores.

## Tests

A test stands beside the code it checks, or in another file that imports it. `zeus test` runs it, and `zeus run` and `zeus build` leave it out.

```zeus test mean.zs
def mean(xs: Float[]) -> Float
  return 0.0 if xs.empty?

  xs.sum / xs.length
end

describe("mean") do
  test("of two numbers") do
    assert_eq(mean([1.0, 2.0]), 1.5)
  end

  test("of nothing") do
    assert_eq(mean([]), 0.0)
  end
end

test("an index out of bounds stops the program") do
  xs = [1, 2]
  message = assert_raises("out of bounds") do
    xs[xs.length]
  end
  assert_contains(message, "index 2")
end
```

```output
ok   mean.zs (3 tests)
3 tests, in 60 ms
```

| Assertion | Fails unless |
|---|---|
| `assert(condition)`, `assert_not(condition)` | the condition is true; is false |
| `assert_eq(a, b)`, `assert_ne(a, b)` | both are the same, `b` being what is expected; are different |
| `assert_null(x)`, `assert_not_null(x)` | `x` is `nil`; is a value, and the lines after it can use it |
| `assert_gt(a, b)`, `assert_lt(a, b)` | `a` is greater; is less |
| `assert_contains(x, part)` | the text or the array has this part in it |
| `assert_hash_has_key(h, key)` | the key is there |
| `assert_raises("part") do … end` | the block fails with a message that has this part. It gives the message. The part can be left out |

A last argument says why it matters: `assert_eq(total, 3, "the cart")`. A failure shows both values: `the cart: expected 3, got 2`.

These are the names and the messages of Soli, where the same file of tests runs too if each `test` is in a `describe`. The assertions also work outside of tests: there, one that fails stops the program like any [error](#errors).

[`zeus test`](/docs/command-line#test) has options to choose the tests and to give the results to a tool.

## What a library keeps

A function starts from its arguments each time. What a server calls often may need more: a table, a file that it has read, the weights of a model. `keep`, at the top of a file, makes a value that stays from one call to the next:

```zeus run
struct Shelf
  names: String[]
  sold: Hash<String, Int>

  def sell(name: String, count: Int) -> Int
    @names.push_copy(name) unless @sold.has_key(name)
    @sold[name] = @sold.get(name, 0) + count
    @sold[name]
  end
end

keep shelf = Shelf.new(names: opened(), sold: {})
keep calls = 0

def opened -> String[]
  print("open the shop")
  []
end

export def sell(name: String, count: Int) -> Int
  calls += 1
  shelf.sell(name, count)
end

export def report -> String
  "#{calls} calls, #{shelf.names.join(" and ")}"
end

print(sell("figs", 3))
print(sell("pears", 1), sell("figs", 2))
print(report())
```

```output
open the shop
3
1 5
3 calls, figs and pears
```

The first call that needs such a value makes it. If that fails, the call fails, and the next one tries again.

- Only a function with `export def` sees what is kept, and so do the other lines with `keep`. It gives it as an argument to the functions that need it, as `shelf.sell` here.
- Only its host calls a function that uses it: C, [Python](/docs/python), [Soli](/docs/soli#values-that-stay), [JavaScript](/docs/browser), or the lines at the top of the program and its [tests](#tests).
- A call can change it: a number, a field, an element. What the call itself makes [ends with it](/docs/memory), so it cannot go in. `push_copy` and `h[k] = text` put a copy there.
- The calls that use what is kept take turns, whatever their threads. The others do not wait.
- An array that [the graphics card](#the-graphics-card) uses stays there between the calls.
- A call that fails leaves what it had already changed.

## Built-in functions

| Function | Does |
|---|---|
| `print(a, b, …)` | writes the values separated by spaces, then a new line |
| `len(x)` | the length of an array or a string |
| `swap(xs, i, j)` | exchanges two elements |
| `int(x)`, `float(x)` | a number, from [a text](#numbers-in-a-text) or from another number |
| `clock()` | seconds, as a `Float`, to measure a duration |
| `assert(condition)` | stops the program when the condition is false. There are [others](#tests) |

## Calling C

`extern def` names a C function of the standard library. Numbers and `Bool` can cross.

```zeus run
extern def cos(x: Float) -> Float

print(cos(0.0))
```

```output
1
```

For the other direction, see [Libraries for C](/docs/c).

## Differences from Soli

A program that uses only what the two languages share prints the same thing in both, and the test suite checks it. They differ here:

- A condition must be a `Bool`. There is no truthiness: write `x != nil`, not `if x`.
- A value that may be `nil` has a type that says so, and the compiler asks for a test. In Soli, using `nil` stops the program.
- A variable keeps its type, and one made in a block ends with it.
- The fields of a struct can be assigned, and a struct can have methods and types such as `<T>`. In Soli, only classes have them.
- `File.glob` sorts the names and gives them as they were asked, without `./`. `File.read` accepts any bytes. `File.write` and the others that change a file give no value.
- `JSON.parse` gives the type that is needed, or a `Json`. In Soli it gives hashes and arrays that hold anything.
- `Array.new(n, value)`, `File.read_part`, `exit`, `swap`, `push_copy`, `keep` and `parallel for` exist only in Zeus.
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
- A pattern is one of those [listed here](#enums): there are none for arrays, for hashes or for types.
- A value of an enum is read with `match`, not with `s.radius`.

## Not in the language yet

Threads that live longer than a loop, and [the graphics card](#the-graphics-card) in a program on macOS: there, `gpu for` runs on the cores. There are no classes: a struct has [methods](#methods), but no parent. The compiler runs on Linux, macOS and [Windows](/docs/getting-started#on-windows).
