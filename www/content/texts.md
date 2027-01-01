# Texts, files and JSON

What a program reads and what it writes.

For a complete file-processing example with line numbers in errors, see the [CSV tutorial](/docs/tutorial). Look up [String.split](/docs/api#string-split) and other signatures in the standard library.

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

`int(s)` and `float(s)` read a number, and [fail](/docs/tests#errors) if the text is anything else. `s.to_i` and `s.to_f` never fail: they ignore the spaces around, accept a comma for the point, and give 0 when they find no number. The `Float` is always the nearest one to what is written.

A loop over bytes uses `bytesize`, `byte` and `byteslice`: they take constant time, where `length`, `substring` and `index_of` count characters.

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
| `System.status(["ls", "-l"])` | [runs another program](#other-programs), and gives its exit code |
| `System.warn(text)` | writes a text on the error output, then a new line |
| `getenv(name)`, `hasenv(name)` | a variable of the environment, or `nil`; whether it is there |
| `exit(code)` | ends the program at once, and leaves `finally` out |

What cannot be done is an [error](/docs/tests#errors) that says why. `File.read("/dev/stdin")` reads all the input that `input` has not read.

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

### Other programs

This feature requires a [source build](/docs/getting-started#build-the-compiler) after 1.3.0.

`System.status` runs a program, waits for its end and gives its exit code. The program has the same input and the same outputs as yours.

```zeus
code = System.status(["clang", "-O2", "hello.c", "-o", "hello"])
if code != 0
  System.warn("clang stopped with #{code}")
  exit(code)
end
```

- Each text is one argument, whatever it contains. No shell reads them: a space, a `*` or a `;` has no other meaning.
- The program is looked for on the `PATH`, unless its name has a `/`. When it cannot start, this is an [error](/docs/tests#errors).
- A program that the system stops gives 128 and the number of the signal, as in a shell.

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

An `Int` keeps its 64 bits. What does not go is an [error](/docs/tests#errors) that says where:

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
