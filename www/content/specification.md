# Specification

This page says exactly what a Zeus program means, and what will not change. [Language](/docs/language) teaches the same things with more words.

For a searchable view of the built-in signatures, see the [standard library](/docs/api). Check [the changelog](/docs/changelog) for features added since the latest release.

The tests of the compiler run every example here. They also read the [grammar](#grammar), and compare it with the compiler on all the programs of the repository and on thousands that they write.

## The promise

It starts with version 1.0. A program that the compiler accepts, and that means what this page says, keeps its meaning with every later 1.x: it is accepted, and gives the same answers.

- What is an error today can become valid later. New things take that place.
- A word that a later version adds is special only where no name can stand today. So the names of your programs stay free.
- A function, a type or a method that a later version adds never takes the place of one that a program defines.
- Libraries keep the same calls: the [C header](/docs/c), the manifest and its `abi`. The manifest and the `--json` outputs can only gain fields.
- The commands and the options of `zeus` stay, and so do the codes of the errors.

These can change with any version:

- the words of messages, the layout that `zeus fmt` gives, and what `zeus context` shows,
- speed, and the memory that a program takes,
- the last digits of `sum`, of `dot` and of the totals of a `parallel for`. One version gives the same ones on every machine.
- the last digits of what `Math` computes, and `x.pow(y)`. Most of these functions are those of the system or of the browser, so they can also change from one machine to another.

When the compiler does something else than what this page says, the compiler is wrong. It is corrected, and the [changelog](/docs/changelog) tells it. The programs of every past version are [tried again](/docs/internals#tests) at each change.

## Source text

A program is a text in UTF-8, in a file whose name ends with `.zs`.

- Spaces and tabs only separate words. `#` starts a comment, up to the end of the line.
- The end of a line ends a statement. It does not count between `(…)`, `[…]` or the `{…}` of a hash, before a line that starts with `.` and a name, and where the grammar has `[ NEWLINE ]`: after an operator, for example. Inside a block, it counts again.
- A name has letters without accents, digits and `_`, and does not start with a digit. It can end with `?` if it does not start with a capital. Capitals and small letters are different.
- These words are not names, except after a `.`, and before the `:` of a field or of an argument:

```text
def end return if elsif else unless while for in break next let const struct
arena import export extern true false nil and or not do self enum match case
when try catch finally rescue throw
```

- `begin`, `then`, `keep`, `parallel` and `gpu` are special only where the grammar has them, and `fn` only before a `(`.
- `_` between digits is ignored. `0x` and `0b` write the bits of an `Int`, up to 64 of them, so `0xffffffffffffffff` is -1. A `Float` has digits on both sides of its point, or an exponent. It is the nearest one to what is written.
- A text is between `"`, and can have several lines. `\n`, `\t`, `\r`, `\0`, `\"`, `\\` and `\#` are single characters, and `\u{e9}` the character with this number. No other `\` is valid. `#{…}` holds an expression, which can have texts itself.

```zeus run
print(1_000, 0xff, 0b101, 0xffffffffffffffff, 2.5e-3)
print("a \u{e9} #{"b #{1 + 1}"} \#{c}")
long = [1, 2, 3]
  .map { |x| x * 2 }
  .filter { |x| x > 2 }
print(long.sum +
  1)
```

```output
1000 255 5 -1 0.0025
a é b 2 #{c}
11
```

## Grammar

`[ x ]` can be left out, and `{ x }` can come any number of times, or none. These are kinds of words:

| Word | Is |
|---|---|
| `NAME` | a name |
| `TYPE` | a name that starts with a capital |
| `VARIABLE` | a name that does not |
| `FIELD` | `@` and a name, without a space |
| `KEYWORD` | one of the words that are not names |
| `INT`, `FLOAT` | a number, without a sign |
| `STRING` | a text |
| `TEXT` | a text without `#{…}` |
| `NEWLINE` | one or more ends of lines that count |

```grammar
program     = { declaration | statement NEWLINE }

declaration = "import" TEXT NEWLINE
            | "const" NAME "=" expression NEWLINE
            | "keep" NAME [ ":" type ] "=" expression NEWLINE
            | [ "pure" ] [ "export" ] "def" NAME signature NEWLINE lines "end" NEWLINE
            | "extern" "def" NAME signature NEWLINE
            | "struct" NAME [ generics ] NEWLINE { field NEWLINE | method } "end" NEWLINE
            | "enum" NAME [ generics ] NEWLINE
              { variant ( "," [ NEWLINE ] | NEWLINE ) | method } "end" NEWLINE
method      = [ "pure" ] "def" ( NAME | KEYWORD ) signature NEWLINE lines "end" NEWLINE
signature   = [ generics ] [ "(" [ parameter { "," parameter } [ "," ] ] ")" ] [ "->" type ]
generics    = "<" NAME { "," NAME } ">"
parameter   = NAME ":" type
field       = ( NAME | KEYWORD ) ":" type
variant     = NAME [ "(" [ field { "," field } [ "," ] ] ")" ]
type        = "Fn" "(" [ type { "," type } [ "," ] ] ")" "->" type
            | NAME [ "<" type { "," type } ">" ] { "[" "]" | "?" }
held        = NAME [ "<" held { "," held } ">" ] { "[" "]" | "?" }

lines       = { statement NEWLINE }
statement   = block | simple [ ( "if" | "unless" ) expression ]
simple      = "let" NAME [ ":" type ] "=" expression
            | "return" [ expression ] | "throw" expression | "break" | "next"
            | expression [ assign [ NEWLINE ] expression ]
assign      = "=" | "+=" | "-=" | "*=" | "/=" | "%=" | "&=" | "|=" | "^=" | "<<=" | ">>=" | "??="
block       = choice
            | "while" expression NEWLINE lines "end"
            | "for" NAME "in" expression [ ( ".." | "..." ) expression ] NEWLINE lines "end"
            | ( "parallel" | "gpu" ) "for" NAME "in" expression ( ".." | "..." ) expression
              NEWLINE lines "end"
            | "arena" NEWLINE lines "end"
choice      = "if" expression NEWLINE lines
              { "elsif" expression NEWLINE lines } [ "else" NEWLINE lines ] "end"
            | "unless" expression NEWLINE lines [ "else" NEWLINE lines ] "end"
            | "case" expression NEWLINE when { when } [ "else" way ] "end"
            | "case" NEWLINE where { where } [ "else" way ] "end"
            | "match" expression NEWLINE { arm ( "," [ NEWLINE ] | NEWLINE ) } [ arm ] "end"
            | "try" NEWLINE lines ( catch [ finally ] | finally ) "end"
when        = "when" test { "," [ NEWLINE ] test } does
where       = "when" expression { "," [ NEWLINE ] expression } does
does        = "then" statement NEWLINE | NEWLINE lines
way         = statement NEWLINE | NEWLINE lines
test        = expression [ ( ".." | "..." ) expression ]
arm         = pattern { "|" [ NEWLINE ] pattern } [ "if" expression ] "=>" [ NEWLINE ]
              ( "begin" NEWLINE lines "end" | statement )
pattern     = NAME "." NAME [ "(" [ pattern { "," pattern } [ "," ] ] ")" ]
            | VARIABLE | "nil" | "true" | "false" | TEXT | [ "-" ] ( INT | FLOAT )
catch       = "catch" [ NAME | "(" NAME ")" ] NEWLINE lines
finally     = "finally" NEWLINE lines

expression  = or { "??" [ NEWLINE ] [ "throw" ] or } [ "rescue" [ NEWLINE ] expression ]
or          = and { ( "or" | "||" ) [ NEWLINE ] and }
and         = equality { ( "and" | "&&" ) [ NEWLINE ] equality }
equality    = comparison { ( "==" | "!=" ) [ NEWLINE ] comparison }
comparison  = bits { ( "<" | "<=" | ">" | ">=" ) [ NEWLINE ] bits }
bits        = mask { ( "|" | "^" ) [ NEWLINE ] mask }
mask        = shift { "&" [ NEWLINE ] shift }
shift       = sum { ( "<<" | ">>" ) [ NEWLINE ] sum }
sum         = product { ( "+" | "-" ) [ NEWLINE ] product }
product     = unary { ( "*" | "/" | "%" ) [ NEWLINE ] unary }
unary       = ( "-" | "!" ) unary | "not" equality | postfix
postfix     = value { "." NAME call | "[" expression "]" }
call        = "(" arguments ")" [ code ] | [ bars-code ]
arguments   = [ argument { "," argument } [ "," ] ]
argument    = [ ( NAME | KEYWORD ) ":" ] expression
code        = "{" [ bars ] inside "}" | "do" [ bars ] NEWLINE lines "end"
bars-code   = "{" bars inside "}" | "do" [ bars ] NEWLINE lines "end"
bars        = "||" | "|" [ NAME { "," NAME } [ "," ] ] "|"
inside      = [ NEWLINE ] { statement NEWLINE } [ statement ]
value       = INT | FLOAT | STRING | "true" | "false" | "nil" | "self" | choice
            | FIELD call
            | "fn" "(" [ NAME { "," NAME } [ "," ] ] ")" ( "{" inside "}" | expression )
            | NAME [ "(" arguments ")" [ code ] ]
            | TYPE "<" held { "," held } ">" "." NAME call
            | "(" expression ")"
            | "[" [ expression { "," expression } [ "," ] ] "]"
            | "{" [ pair { "," pair } [ "," ] ] "}"
pair        = expression ( ":" | "=>" ) expression
```

What the rules do not say:

- `{` starts a block right after the `)` of a call, and when `|` follows it. Anywhere else it starts a hash.
- When a statement starts with `if`, `unless`, `case`, `match` or `try`, it ends with its `end`. To go on, as in `(match n … end) + 1`, write parentheses.
- Right after `return`, `if` and `unless` start a condition, as in `return if done`. To return what an `if` gives, write parentheses around it.
- `<` after a name that starts with a capital opens types if they close right before a `.`. If not, it compares.
- `>>` closes two lists of types at once.
- The key of a hash is not a name alone before a `:`, since it could be read as a text. Write `{"a": 1}`, or `{a => 1}`.
- A `test` and a `describe` are calls with a text and a block, at the top of a file or in a `describe`.
- A program can have 5,000 levels, one inside another. In `a + b + c`, `x.f.g` or a list of `elsif`, each one more counts for a level.

## Files and names

A program is one file, with those it imports. The path of an `import` starts from the folder of the file that has it. A file is read once, even if several import it, or if two import each other.

- The statements at the top of the main file run in order. Other files only declare.
- Functions, structs, enums and constants can be used before the line that declares them. Two files cannot declare the same name, and a file sees only its own names and those of the files that it imports itself. A function, a method or a constant whose name starts with `_` is seen by its own file only.
- A constant is a text, a `Bool`, or a number that the compiler computes from literals, `Math.pi`, `Math.e`, other constants and the operators. Its value fits, and is not divided by zero.
- `keep` makes a value that stays from one call to the next. The first call that uses it computes it, after those that its own expression uses. When that fails the call fails, and the next one computes it again. Only the functions with `export def` and the other lines with `keep` see it.
- A function that uses such a value is called by the host of the library, by the statements at the top of the main file and by its tests, and by nothing else. These calls run one after another. One that is made during another one, on the same thread, is an error.
- Assigning to a name that does not exist makes a variable, up to the end of the block it is in. `let` does the same, and refuses a name that exists.
- A function sees its parameters, its variables and the constants, but not the variables of the top level. A block sees the variables around it.
- The variable of a `for` and those of a block are new, and hide a variable of the same name for that time. A name in a pattern is a new variable too, but it cannot be one that exists. That of a `for` and those of a pattern cannot be assigned.
- A variable and a function can have the same name: a function is always followed by `(`.
- A function that [comes with the language](#names-that-come-with-the-language) cannot be defined again, and no struct can have the name of [its types](#the-types).

```zeus run
x = 1
for x in 2..3
  print(x)
end
[4].each { |x| print(x) }
len = 5
print(x, len, len([6, 7]))
```

```output
2
3
4
1 5 2
```

```zeus E0201
limit = 3

def f -> Int
  limit
end

print(f())
```

## Types

The types are [those of the language](#the-types), the structs and enums of the program, and those made from another: `T[]`, `T?`, `Hash<K, V>`, where `K` is `Int` or `String`, and `Fn(…) -> …` for a parameter. `T?` cannot be made from another `T?`.

An array has its elements side by side: 8 bytes for each `Int` and `Float`, 4 for `Int32` and `Float32`, 2 for `Int16` and `Float16`, 1 for `Int8`, `Byte` and `Bool`.

Numbers, `Bool`, texts, vectors, structs and enums are **values**: a variable, a parameter, a field and an element each have their own. Arrays and hashes are **shared**: a copy is the same array under another name.

```zeus run
struct Box
  size: Int
  items: Int[]
end

a = Box.new(1, [1])
b = a
b.size = 2
b.items.push(5)
print(a, b)
```

```output
Box(size: 1, items: [1, 5]) Box(size: 2, items: [1, 5])
```

Every expression has one type, that the compiler knows. A variable keeps the type of its first value, or the one that `let` says.

### Conversions

Where a type is needed, for a variable, an argument, a field, an element or a result, only these are done without being written:

- a number that the compiler can compute, as it does for a [constant](#files-and-names), takes the type of number that is needed. An integer has to fit in it, and one with a point is never an integer,
- `Int` to `Float` and `Float32`, and `Float32` to `Float`,
- `Byte`, `Int8`, `Int16` and `Int32` to `Int`, then as above, and to one of them that has all their numbers. `Float16` to `Float32`, then as above,
- `T` to `T?`, and `nil` to any `T?`,
- an array literal, element by element. An array that exists is never converted.

The other conversions are methods: `to_i`, `to_f`, `to_f32`, `to_f16`, `to_byte`, `to_i8`, `to_i16`, `to_i32`, `to_s`.

```zeus run
let few: Int8[] = [1, 2]
let half: Float? = few[1]
let exact: Float32[] = [1, 0.1]
print(half ?? 0.0, exact)
print(300.to_byte, (-1).to_byte, 1e300.to_i, (0.0 / 0.0).to_i, -2.7.to_i)
```

```output
2 [1, 0.1]
44 255 9223372036854775807 0 -2
```

`to_byte` keeps the 8 low bits. `to_i8`, `to_i16` and `to_i32` fail when the number does not fit. `to_i` drops what follows the point, gives the nearest `Int` when the number is too large, and 0 for `nan`.

## Expressions

The parts of an expression are computed from left to right, each one once: the value on the left of an operator before the right, the value of a method before its arguments, the arguments in the order in which they are written. In `xs[i] = v`, `xs` comes first, then `i`, then `v`. In `xs[i] += v`, `xs` and `i` are computed once.

`and`, `or`, `??` and `rescue` compute their right side only if they need it. `&&`, `||` and `!` are `and`, `or` and `not`, but `!` holds tighter than an operator, and `not` looser than a comparison.

```zeus run
def say(n: Int) -> Int
  print("say", n)
  n
end

xs = [0, 0]
xs[say(1)] += say(2) * say(3)
print(xs, not say(4) == 5, false and say(6) == 6)
```

```output
say 1
say 2
say 3
say 4
[0, 6] true false
```

### Numbers

| Operator | On `Int` | On `Float` and `Float32` |
|---|---|---|
| `+ - *` | exact, or fails if 64 bits are not enough | IEEE 754, to the nearest |
| `/` | drops the remainder, so `-7 / 2` is `-3`. Fails on zero | IEEE 754: `inf` or `nan` on zero |
| `%` | what `/` drops, with the sign of the left side. Fails on zero | the same, exact |
| `<<`, `>>` | uses the 6 low bits of the count. `>>` keeps the sign | |
| `&`, `\|`, `^` | bit by bit | |

- An `Int` with a `Float` or a `Float32` is converted to it first, and a `Float32` with a `Float` gives a `Float`. A literal takes the type of the other side.
- `nan` is not equal to anything, and is neither less nor more. `min` and `max` go through the elements as a loop that keeps one if it beats the one before, so `nan` stays only when it comes first. `sort` puts it last.
- The operations are done as they are written: the compiler does not change their order, or join a product and a sum in one instruction, which would round differently.

```zeus run
nan = 0.0 / 0.0
print(-7 / 2, -7 % 2, 7 % -2, -7.5 % 2.0)
print(1 << 65, -8 >> 1, -2.pow(2), 6 & 3 == 2)
print(nan == nan, [1.0, nan].min, [nan, 1.0].min, [3.0, nan, 1.0].sort)
print(9223372036854775807 + 1 rescue 0)
```

```output
-3 -1 1 -1.5
2 -4 -4 true
false 1 NaN [1, 3, NaN]
0
```

### Equal, and in order

`==` works on two values of the same type, on two numbers, and on a `T?` with a `T`. It looks at all that they hold: two arrays are equal when their elements are, in the same order, two hashes when they have the same pairs, in any order. `nil` is equal to `nil` only.

`<` and the others work on two numbers, or on two texts, which they compare byte by byte.

### Print

`print`, `to_s` and `#{…}` give the same text:

- an `Int` in base 10. A `Float` with the fewest digits that read back as the same number, never with an exponent, and without a point when it is whole. The others are `inf`, `-inf` and `NaN`,
- a text as it is, and between quotes inside a struct or an enum,
- `[1, 2]`, `{a => 1}`, `Point(x: 1, y: 2)`, `Shape.Circle(2)`, and `null` for `nil`. A struct or an enum that has a method `to_s` is shown with it.

`inspect` is the same with every text between quotes, and its escapes.

```zeus run
struct Tag
  name: String
end

print(1.0, 0.1 + 0.2, 1e21, 1e-7, 0.1.to_f32, -1.0 / 0.0)
print(["a"], {"k" => [1.5]}, Tag.new("a"), ["a\n"].inspect)
```

```output
1 0.30000000000000004 1000000000000000000000 0.0000001 0.1 -inf
[a] {k => [1.5]} Tag(name: "a") ["a\n"]
```

### At the edges

- `xs[i]`, `s.byte(i)` and `xs.pop` fail when there is nothing there. A negative index fails too, except a literal such as `xs[-1]`.
- `take`, `drop`, `slice`, `substring` and `byteslice` give what there is of what is asked, which can be nothing. `take` and `drop` fail on a negative number. In a `slice`, or for the start of a `substring`, a negative number counts from the end.
- `int(s)` and `float(s)` fail unless the whole text is a number. `to_i` and `to_f` give 0 instead, and the largest `Int` when it is too large.
- `split` keeps the empty parts, so there is always one more part than separators.
- `"a".count("")` counts one more place than there are characters, and `replace("", t)` writes `t` in each.

```zeus run
xs = [1, 2, 3]
print(xs.take(9), xs.slice(-2), xs.slice(2, 9), xs.slice(5, 6), xs.drop(-1) rescue [0])
print("héllo".substring(3, 99), "héllo".substring(-2), "a".byteslice(1, 5) == "")
print("12abc".to_i, " 42 ".to_i, int("12abc") rescue -1)
print("a,,b,".split(",").inspect, "".split(",").inspect, "a b".split.inspect)
print(2.5.round, (-2.5).round, 1.005.round(2), "ab".lpad(4, "-"), "ab".lpad(1))
```

```output
[1, 2, 3] [2, 3] [3] [] [0]
lo lo true
0 42 -1
["a", "", "b", ""] [""] ["a", "b"]
3 -3 1.01 --ab ab
```

## Statements

- A condition is a `Bool`.
- `for i in a..b` computes `a` and `b` once, before the first turn, and counts up by one. `a..b` has `b`, and `a...b` does not. When `a` is greater, there is no turn.
- `for x in xs` computes `xs` once, and goes on until the end that the array has now: it also visits what the loop adds. `x` is a copy of the element.
- `for c in text` gives the characters. `for k in h` gives the keys, in the order in which they came. The loop can delete keys, and fails when one is added.
- `each`, `map` and the others that take a block do not visit what is added after they start. They stop earlier if the array becomes shorter. `next` and `break` work in the block of `each` and of `each_with_index`.
- `case x` computes `x` once, and compares it with `==` to each value, in order, until one is equal. `a..b` and `a...b` test that `x` is between.
- `match x` computes `x` once, and tries the patterns in order, then the `if` of the first that fits. An arm with several, as in `0 | 7`, fits when one of them does, and they name nothing. All the values of the type must be covered, and no arm can be useless.
- An expression alone on its line is a call, or an error. What the call gives is lost.

`if`, `unless`, `case`, `match` and `try` have a value where one is needed: that of the last expression of the way they take. Every way then gives a value of one type, or leaves.

```zeus run
n = 2
for i in 0...n
  n = 10
  print("turn", i)
end

xs = [1, 2]
for x in xs
  xs.push(x * 10) if x < 100
end
print(xs)
ys = xs.map { |x| xs.length }
xs.each { |x| xs.push(0) }
print(ys.length, xs.length)
```

```output
turn 0
turn 1
[1, 2, 10, 20, 100, 200]
6 12
```

## Functions and blocks

A [pure function](/docs/language#pure-functions) cannot mutate its inputs or perform external side effects. The compiler reports [E0218](/docs/errors#e0218) when it cannot prove this.

- A parameter is a variable of the function: assigning to it changes nothing for the caller. A field of a parameter cannot be assigned, since the caller would not see it.
- The result is the value of the last expression, or that of a `return`. When a function has a type, all its ways give a value.
- A recursion that goes too deep fails. How deep depends on the system.
- `def f<T>` has one version for each type that it is called with. The types come from the arguments. The body is checked for each of them.
- A block is an argument, and only that: a function can call it or give it to another one. It uses and changes the variables around it.
- `return` cannot be in a block. `next` and `break` can be in the block of `each`, `each_with_index` and `each` of a hash only.

## Structs and enums

- `Name.new` takes the fields in order, or by name in any order. A field whose type is `T?` can be left out.
- `v.with(x: 1)` is a copy with other values. `v.x = 1` changes a variable, a field of one, or an element of an array or a hash.
- A method works on a copy of the value. When it assigns a field, the copy takes the place of the value at the end, if the method did not fail. So it must be called on something that can be assigned.
- `@x` is `self.x`, and `@f(1)` is `self.f(1)`. A field and a method cannot have the same name.
- A struct or an enum cannot hold itself, except in an array or a hash.
- An enum is made with `Shape.Circle(2.0)`, read with `match`, and `v.variant` is the name of its variant.

```zeus run
struct Counter
  n: Int

  def add(x: Int)
    @n += x
    throw "too much" if @n > 5
  end
end

c = Counter.new(1)
c.add(2)
try
  c.add(10)
catch e
  print(e, c.n)
end
```

```output
too much 3
```

## Values that can be absent

A `T?` is used as a `T` only where the compiler knows that it is there. It knows it of a variable, not of a field or of an element:

- after an assignment of a value that is there, up to the next one,
- where `x != nil` is true: in an `if`, in the condition of a `while` and its body, on the right of `and`, in an arm after `nil`,
- where `x == nil` is false: in the `else`, on the right of `or`, after an `if x == nil` whose way leaves.

A loop that assigns `nil` to `x`, or a block that does, makes it forget.

`a ?? b` is a `T`, or a `T?` when `b` can be absent too. `a ?? throw "…"` is a `T`.

## Errors

An error is a text. It comes from `throw`, or from the language: an index out of bounds, a key that is missing, a division by zero, a number that does not fit, a recursion that is too deep, an assertion, a file.

- It leaves the calls and the blocks one after the other, up to the first `try` whose `catch` or `finally` is around. Without one, the program writes `error: ` and the text on its error output, and ends with the code 1.
- `finally` runs once, in every case, after the lines of the `try` and of the `catch`. An error in it takes the place of the first. `return`, `break` and `next` cannot leave it.
- What was done stays done, except the fields of a method that fails, and the totals of a `parallel for` that fails.
- `exit(n)` ends the program there: no `finally` runs.

```zeus run
def f(n: Int) -> Int
  try
    return 1 if n == 0

    throw "no"
  catch e
    return 2
  finally
    print("finally")
  end
end

print(f(0), f(1))
print([1][3] rescue 9, {"a": 1}["b"] rescue 8)
```

```output
finally
finally
1 2
9 8
```

## JSON

`JSON.parse(text)` gives a value of the type that is needed where it is written. When none is, it gives a `Json`. `JSON.stringify(x)` gives a text without spaces.

- A text is what [RFC 8259](https://www.rfc-editor.org/rfc/rfc8259) describes, and nothing more: no comment, no comma at the end, no `NaN`. All of it is checked, also what the type has no place for. Arrays and objects go up to 200 levels, one inside another.
- A number without a point or an exponent that fits is an `Int` in a `Json`. Any other is a `Float`, the nearest one. A `Float32` is the nearest to this `Float`. A whole number is never read from `1.0` or `1e3`.
- `\ud83c\udf89` is one character, and half of one is an error. Bytes that are not UTF-8 stay as they are.
- When a key comes twice, the last value stays.
- A struct needs all its fields but those that can be absent. A key that it does not have is left out.
- The keys of a `Hash<Int, V>` are whole numbers between quotes.
- A variant with values is an object with one key, its name, whose value is an object with its fields. A variant without values is its name, or an object with its name and any value.
- A type that has a vector in it cannot be read or written.
- `JSON.stringify` writes the fields in the order of the struct, those that are `nil` as `null`, and the pairs of a hash in their order. A `to_s` of the program changes nothing.
- A float has the shortest digits that give it back, with a point or an exponent: `2.0`, `1e16`, `0.00001`, `1e-6`. `nan` and the infinities are `null`.
- `"`, `\` and the characters before the space are written with a `\`. The others are as they are.

`Json` is an enum like another, that every file sees. A program that declares a type `Json` has no other one, and has to say what `JSON.parse` reads.

```zeus run
enum Shape
  Circle(radius: Float)
  Empty
end

let shapes: Shape[] = JSON.parse("[{\"Circle\": {\"radius\": 2}}, \"Empty\", {\"Empty\": null}]")
print(JSON.stringify(shapes))
let last: Hash<Int, Int?> = JSON.parse("{\"7\": 1, \"8\": null, \"7\": 2}")
print(JSON.stringify(last), JSON.stringify([1.0, 1e16, 0.0 / 0.0]))
```

```output
[{"Circle":{"radius":2.0}},"Empty","Empty"]
{"7":2,"8":null} [1.0,1e16,null]
```

## Arenas

What a program makes lives in an arena: that of the program, or that of the closest `arena` block that runs, including in the functions it calls. An `arena` block gives all of it back when it ends, however it ends.

The compiler refuses a program that could use something after it was given back. It judges by bounds, so it also refuses some that would be right; what it refuses can only shrink with time. A value goes out of an arena when it holds no text, array or hash made in it. `push_copy`, and `h[k] = v` for texts, make a copy where it must live.

A turn of a `parallel for` is an arena.

## Parallel loops

`parallel for` gives what the loop without `parallel` gives, except the last digits of totals of floats. The compiler refuses what could give another answer: [the rules](/docs/cores).

- The totals of floats are added in 1024 parts of the turns, in order, whatever the number of cores.
- When turns fail, the error is that of the first one in the order of the loop. Turns after it may have run.
- When two of its variables hold the same array and a turn could read what another one writes, the loop fails before its first turn.
- It also fails there when a turn that uses its row [from some place on](/docs/cores#rows) would go out of it.

`gpu for` follows the same rules, and a turn is limited to what [a graphics card](/docs/graphics-card) can do. A card may run the turns, or the cores. Then:

- An operation on `Float32` may differ from the one of the cores in its last digits. A card may take a number smaller than 1.2e-38 for zero, and give any number where the cores give an infinity or no number.
- What the card cannot compute, the cores compute from the start of the loop: a number of more than 32 bits, a loop with a wrong index, a division by zero, a `throw` or an `assert` that fails, a `while` of more than 20 million turns.

## Libraries

`export def` can take numbers, `Bool`, texts, and arrays of numbers and `Bool`, and give the same. [From C](/docs/c) has the type of each, and [Soli](/docs/soli), [Python](/docs/python), [Ruby](/docs/ruby#values-and-arrays) and [JavaScript](/docs/browser) what they become there.

- An array is used in place: the caller sees the elements that the function changes. After a `push`, the function has its own copy. The Ruby binding passes a native buffer and copies changes back to the original Ruby object, even on failure.
- A text or an array that a function gives is a copy for the caller, who gives it back with the function `free` of the library.
- A call that fails gives back all that it made. Its text stays until the next failure of the same thread, and the library can be called again.

## Names that come with the language

In what follows, `T`, `U`, `K` and `V` stand for any type, `acc` for what a block gave the time before, and `{ … }` for a block.

### Functions

| Name | Is |
|---|---|
| `print(a, b, …)` | Writes the values separated by spaces, then a new line. |
| `len(x) -> Int` | The length of an array, of a hash or of a text. |
| `swap(xs: T[], i: Int, j: Int)` | Exchanges two elements of an array. |
| `int(x) -> Int` | The number that a text is, or a number without what follows its point. Fails if the text is anything else. |
| `float(x) -> Float` | The number that a text is, or an integer as a float. Fails if the text is anything else. |
| `clock() -> Float` | Seconds, to measure a duration. |
| `exit(code: Int)` | Ends the program at once, and leaves `finally` out. |
| `input(question: String) -> String?` | One line of the input, or `nil` when there is no more. The question can be left out. |
| `getenv(name: String) -> String?` | A variable of the environment, or `nil`. |
| `hasenv(name: String) -> Bool` | Is this variable in the environment? |
| `mkdir_p(path: String)` | Makes a folder, and those above it when they are missing. |
| `fn(x) …` | A block, written as an argument: `xs.reduce(fn(sum, x) sum + x, 0)`. |
| `assert(condition: Bool)` | Fails if the condition is false. A last argument can say why it matters, as for all the assertions. |
| `assert_not(condition: Bool)` | Fails if the condition is true. |
| `assert_eq(a, b)` | Fails if they are different. `b` is what is expected. |
| `assert_ne(a, b)` | Fails if they are the same. |
| `assert_null(x)` | Fails if it is a value. |
| `assert_not_null(x)` | Fails if it is `nil`. The lines after it can use the value. |
| `assert_gt(a, b)` | Fails unless `a` is greater than `b`. |
| `assert_lt(a, b)` | Fails unless `a` is less than `b`. |
| `assert_contains(x, part)` | Fails unless the text or the array has this part in it. |
| `assert_hash_has_key(h, key)` | Fails unless the key is in the hash. |
| `assert_raises(part: String) do … end -> String` | Fails unless the block does, with a message that has this part. It gives the message. The part can be left out. |

### The types

| Name | Is |
|---|---|
| `Int` | A signed integer of 64 bits. |
| `Float` | A number of 64 bits, IEEE 754. |
| `Bool` | `true` or `false`. |
| `String` | A text in UTF-8, which cannot change. |
| `Byte` | An integer from 0 to 255. |
| `Hash` | `Hash<String, Int>`: a value for each key. |
| `Json` | A JSON value of any shape, to read in a `match`. |
| `Float32` | A number of 32 bits, with about 7 digits. |
| `Int8` | An integer of 8 bits, to store many of them. |
| `Int16` | An integer of 16 bits, to store many of them. |
| `Int32` | An integer of 32 bits, to store many of them. |
| `Float16` | A number of 16 bits, to store many of them. |
| `Float32x8` | 8 `Float32` that one instruction computes with. |
| `Floatx4` | 4 `Float` that one instruction computes with. |
| `Fn` | `Fn(Int) -> Int`: a block, which only a parameter can hold. |
| `Void` | What a block gives when it gives nothing. |

### Any value

| Name | Is |
|---|---|
| `to_s -> String` | The value as a text, as `print` shows it. |
| `inspect -> String` | The value as a text, with its texts between quotes. |

### What can be absent, `T?`

| Name | Is |
|---|---|
| `nil? -> Bool` | Is there no value? |

### Arrays, `T[]`

| Name | Is |
|---|---|
| `new(count: Int, value: T) -> T[]` | An array with `count` times the same value. |
| `length -> Int` | The number of elements. |
| `push(x: T)` | Adds an element at the end. |
| `pop -> T` | Removes the last element and gives it. |
| `empty? -> Bool` | Is there no element? |
| `clear` | Removes all the elements. |
| `first -> T?` | The first element, or `nil` when there is none. |
| `last -> T?` | The last element, or `nil` when there is none. |
| `min -> T?` | The smallest element, or `nil` when there is none. |
| `max -> T?` | The largest element, or `nil` when there is none. |
| `includes?(x: T) -> Bool` | Is this element there? Also `include?`, `contains?`, `contains`. |
| `index_of(x: T) -> Int` | The first place of this element, or -1. |
| `count(x: T) -> Int` | How many times this element is there. With a block, for how many elements it gives `true`. |
| `take(n: Int) -> T[]` | A new array with the `n` first elements. |
| `drop(n: Int) -> T[]` | A new array without the `n` first elements. |
| `slice(from: Int, to: Int) -> T[]` | A new array with the elements from `from` until before `to`, or until the end without it. A negative place counts from the end. |
| `reverse -> T[]` | A new array, from the last element to the first. |
| `join(between: String) -> String` | One text with all the elements. |
| `sort -> T[]` | A sorted copy. |
| `sort_by { \|x\| … } -> T[]` | A copy in the order of what the block gives: a number, a `Bool` or a text. |
| `each { \|x\| … }` | Runs the block for each element. |
| `each_with_index { \|x, i\| … }` | Runs the block for each element, with its index. |
| `map { \|x\| … } -> U[]` | An array of what the block gives for each element. |
| `filter { \|x\| … } -> T[]` | An array of the elements for which the block gives `true`. Also `select`. |
| `reduce(fn(acc, x) …, start) -> U` | One value, built from `start` and each element in turn. |
| `find { \|x\| … } -> T?` | The first element for which the block gives `true`, or `nil`. |
| `any? { \|x\| … } -> Bool` | Does the block give `true` for one element? |
| `all? { \|x\| … } -> Bool` | Does the block give `true` for all the elements? |

### Arrays of numbers

| Name | Is |
|---|---|
| `sum` | The sum: a `Float` for floats, an `Int` for integers. |
| `dot(other: T[])` | The sum of the products, element by element. Both arrays have the same length. |

### Arrays of `Float` or `Float32`

| Name | Is |
|---|---|
| `load(i: Int)` | The elements from `i` on, as a vector. |
| `store(i: Int, v)` | Writes a vector in place of the elements from `i` on. |

### Arrays of `Byte`

| Name | Is |
|---|---|
| `to_s -> String` | The text that these bytes are. |

### Arrays of all the other numbers

| Name | Is |
|---|---|
| `to_bytes -> Byte[]` | The bytes of the numbers, as they are in memory. `Float32.from_bytes` reads them. |

### Arrays of `String`

| Name | Is |
|---|---|
| `push_copy(x: String)` | Adds a copy of a text, made where the array lives. |

### Hashes, `Hash<K, V>`

| Name | Is |
|---|---|
| `length -> Int` | The number of keys. |
| `empty? -> Bool` | Is there no key? |
| `get(key: K) -> V?` | The value of a key, or `nil` when it is missing. `h.get(key, other)` gives `other` instead. |
| `has_key(key: K) -> Bool` | Is the key there? |
| `delete(key: K)` | Removes the key, if it is there. |
| `keys -> K[]` | A new array of the keys. |
| `values -> V[]` | A new array of the values. |
| `each { \|key, value\| … }` | Runs the block for each key, with its value. |

### Texts, `String`

| Name | Is |
|---|---|
| `length -> Int` | The number of characters. It reads the whole text: `bytesize` is known at once. |
| `empty? -> Bool` | Is there nothing in it? |
| `bytesize -> Int` | The number of bytes. |
| `byte(i: Int) -> Int` | One byte. |
| `byteslice(start: Int, count: Int) -> String` | A part of the text, by bytes. |
| `bytes -> Byte[]` | A new array with its bytes. |
| `split(by: String) -> String[]` | What is between the separators. Without an argument, each space is one. |
| `lines -> String[]` | The lines, without what ends them. |
| `chars -> String[]` | The characters. |
| `substring(from: Int, to: Int) -> String` | The characters from `from` until before `to`, or until the end without it. A negative `from` counts from the end. |
| `trim -> String` | The text without the spaces around it. Also `strip`. |
| `lstrip -> String` | The text without the spaces on its left. |
| `rstrip -> String` | The text without the spaces on its right. |
| `delete_prefix(start: String) -> String` | The text without this start, if it has it. |
| `delete_suffix(end: String) -> String` | The text without this end, if it has it. |
| `index_of(part: String) -> Int` | The place of a part, counted in characters, or -1. |
| `count(part: String) -> Int` | How many times a part is in it. |
| `includes?(part: String) -> Bool` | Is this part in it? Also `include?`, `contains?`, `contains`. |
| `starts_with?(start: String) -> Bool` | Does it start with this? Also `starts_with`. |
| `ends_with?(end: String) -> Bool` | Does it end with this? Also `ends_with`. |
| `replace(part: String, by: String) -> String` | The text with `by` in place of each `part`. |
| `upcase -> String` | In capital letters. Also `uppercase`. |
| `downcase -> String` | In small letters. Also `lowercase`. |
| `capitalize -> String` | With a capital letter first, and small ones after. |
| `reverse -> String` | From the last character to the first. |
| `lpad(length: Int, with: String) -> String` | The text at the right of `length` characters. Spaces fill the left, or the first character of `with`. |
| `rpad(length: Int, with: String) -> String` | The text at the left of `length` characters. Spaces fill the right, or the first character of `with`. |
| `to_i -> Int` | The integer that the text is, or 0 if it is not a number. `s.to_i(16)` reads another base. `int(s)` fails instead. |
| `to_f -> Float` | The number that the text is, or 0 if it is not one. `float(s)` fails instead. |
| `ord -> Int` | The number of its first character. |

### Every number

| Name | Is |
|---|---|
| `to_s -> String` | The number as a text. `n.to_s(16)` writes an `Int` in another base. |
| `abs` | The number without its sign. |
| `sqrt` | The square root. |
| `clamp(low, high)` | The number, kept between two others. |
| `pow(n)` | The number to a power. That of an `Int` to an `Int` is an `Int`. |
| `zero? -> Bool` | Is it 0? |
| `positive? -> Bool` | Is it more than 0? |
| `negative? -> Bool` | Is it less than 0? |
| `between?(low, high) -> Bool` | Is it between these two, or one of them? |
| `to_f16 -> Float16` | The nearest `Float16`. |

### Integers

| Name | Is |
|---|---|
| `to_f -> Float` | The same number as a `Float`. |
| `to_f32 -> Float32` | The nearest `Float32`. |
| `to_byte -> Byte` | Its 8 lowest bits, from 0 to 255. |
| `to_i8 -> Int8` | The same number, from -128 to 127. Fails if it is not one of these. |
| `to_i16 -> Int16` | The same number, from -32768 to 32767. Fails if it is not one of these. |
| `to_i32 -> Int32` | The same number in 32 bits. Fails if it does not fit. |
| `chr -> String` | The character that has this number. |
| `gcd(other: Int) -> Int` | The greatest common divisor. |
| `lcm(other: Int) -> Int` | The least common multiple. |
| `even? -> Bool` | Is it even? |
| `odd? -> Bool` | Is it odd? |
| `to_i -> Int` | The same number as an `Int`. |

### Numbers with a point

| Name | Is |
|---|---|
| `to_i -> Int` | The number without what follows its point. |
| `round -> Int` | The nearest integer, away from 0 when two are as near. `x.round(2)` is a `Float` with 2 digits after its point. |
| `floor -> Int` | The integer below. |
| `ceil -> Int` | The integer above. |
| `nan? -> Bool` | Is it not a number, as `0.0 / 0.0`? |
| `finite? -> Bool` | Is it neither infinite nor `nan`? |
| `infinite? -> Bool` | Is it infinite? |
| `to_f -> Float` | The same number as a `Float`. |
| `to_f32 -> Float32` | The nearest `Float32`. |

### Every type of number but `Byte`, as `Float.from_bytes(bytes)`

| Name | Is |
|---|---|
| `from_bytes(bytes: Byte[]) -> T[]` | The numbers that these bytes are, as `to_bytes` gives them. |

### Vectors, `Float32x8` and `Floatx4`

| Name | Is |
|---|---|
| `new(x)` | The same number in every lane, or one number for each lane. |
| `sum -> Float` | The sum of the lanes. |
| `min` | The smallest lane. |
| `max` | The largest lane. |
| `abs` | Each lane without its sign. |
| `sqrt` | The square root of each lane. |
| `to_a` | An array of the lanes. |

### Structs

| Name | Is |
|---|---|
| `new(…)` | A value of this type, from those of its fields: in their order, or by name. |
| `with(field: value)` | A copy with other values for these fields. |

### Enums

| Name | Is |
|---|---|
| `variant -> String` | The name of its variant. |

### `Math`

| Name | Is |
|---|---|
| `pi -> Float` | 3.141592653589793 |
| `e -> Float` | 2.718281828459045 |
| `random -> Float` | A number from 0, included, to 1, excluded. |
| `sin(x) -> Float` | The sine of an angle in radians. |
| `cos(x) -> Float` | The cosine of an angle in radians. |
| `tan(x) -> Float` | The tangent of an angle in radians. |
| `asin(x) -> Float` | The angle that has this sine. |
| `acos(x) -> Float` | The angle that has this cosine. |
| `atan(x) -> Float` | The angle that has this tangent. |
| `atan2(y, x) -> Float` | The angle of the point `(x, y)`, from -π to π. |
| `sinh(x) -> Float` | The hyperbolic sine. |
| `cosh(x) -> Float` | The hyperbolic cosine. |
| `tanh(x) -> Float` | The hyperbolic tangent. |
| `exp(x) -> Float` | `e` to the power of `x`. |
| `log(x) -> Float` | The natural logarithm. |
| `log2(x) -> Float` | The logarithm in base 2. |
| `log10(x) -> Float` | The logarithm in base 10. |
| `cbrt(x) -> Float` | The cube root. |
| `hypot(x, y) -> Float` | The length of the vector `(x, y)`. |

### `File`

| Name | Is |
|---|---|
| `read(path: String) -> String` | All of a file, as one text. |
| `read_part(path: String, from: Int, count: Int) -> String` | `count` bytes of a file, or fewer at its end. |
| `lines(path: String) -> String[]` | The lines of a file. |
| `write(path: String, content)` | Writes a text or a `Byte[]` in place of what was there. |
| `append(path: String, content)` | Writes a text or a `Byte[]` after what was there. |
| `exists(path: String) -> Bool` | Is there a file or a folder of this name? |
| `is_file(path: String) -> Bool` | Is it a file? |
| `is_dir(path: String) -> Bool` | Is it a folder? |
| `size(path: String) -> Int` | The number of bytes of a file. |
| `glob(pattern: String) -> String[]` | The names that match, in order, as `*.csv`. |
| `delete(path: String)` | Removes a file. |
| `rename(path: String, to: String)` | Gives a file another name, or another place. |
| `copy(path: String, to: String)` | Copies a file. |

### `System`

| Name | Is |
|---|---|
| `argv -> String[]` | The arguments of the program. |
| `status(command: String[]) -> Int` | Runs another program, waits for its end and gives its exit code. The first text is its name or its path. |
| `warn(text: String)` | Writes a text on the error output, then a new line. |

### `JSON`

| Name | Is |
|---|---|
| `parse(text: String) -> T` | The value that a JSON text is, in the type that is needed there, or a `Json`. |
| `stringify(x) -> String` | The value as a JSON text, without spaces. |

### The variants of `Json`

| Name | Is |
|---|---|
| `Null` | `null`. |
| `Bool(value: Bool)` | `true` or `false`. |
| `Int(value: Int)` | A number without a point or an exponent, which fits in an `Int`. |
| `Float(value: Float)` | Any other number. |
| `String(value: String)` | A text. |
| `Array(items: Json[])` | `[…]`. |
| `Hash(pairs: Hash<String, Json>)` | `{…}`. |
