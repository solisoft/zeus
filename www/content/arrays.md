# Arrays and hashes

An array holds values in order, a hash finds a value by its key, and a block says what to do with each.

When choosing an operation, consider whether you need a new array. [Array.sort](/docs/api#array-sort) makes a sorted copy. For a total over part of an array, `xs.slice(from, to).sum` avoids copying the slice.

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
| `xs.first`, `xs.last` | the element at this end, or [`nil`](/docs/tests#values-that-can-be-absent) when there is none |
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
| `xs.find { \|x\| … }` | the first element for which the block gives `true`, or [`nil`](/docs/tests#values-that-can-be-absent) |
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
| `h.get(k)` | the value of a key, or [`nil`](/docs/tests#values-that-can-be-absent) when it is missing |
| `h.get(k, other)` | the value of a key, or `other` when it is missing |
| `h.has_key(k)` | is the key there? |
| `h.delete(k)` | removes the key, if it is there |
| `h.keys`, `h.values` | a new array of the keys, or of the values |
| `h.length`, `len(h)` | the number of keys |

`h.each do |key, value|` goes over the pairs, and `for key in h` over the keys. A loop can delete keys and change values, but the program stops if it adds a key. `break` and `next` work in the [block](#blocks); to `return` from inside, use `for`.

A hash is shared like an array. It copies a text that would not live as long as itself, so a word cut out in an [arena](/docs/memory) can be a key of a hash made before it.
