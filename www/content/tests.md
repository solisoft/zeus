# Errors and tests

A value that may be missing has a type that says so, what fails says why, and `zeus test` checks the rest. The codes of the compiler, such as `E0202`, are in [Compiler errors](/docs/errors).

For a new function, test one ordinary input, one boundary such as an empty array, and one failure. Jump to [writing tests](#tests) or [running them from the command line](/docs/command-line#test).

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
