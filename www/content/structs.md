# Structs and enums

A struct puts values together under one name. An enum is one thing among several.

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

If a field contains an array, both copies still refer to the [same array](/docs/specification#types). Changing an element through either copy is visible to both.

```zeus run
struct Batch
  prices: Int[]
end

original = Batch.new([120, 240])
copy = original
copy.prices[0] = 90
print(original.prices[0])
```

```output
90
```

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
- A method can take a [block](/docs/arrays#blocks), or have [types that a call decides](#functions-for-any-type).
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
