# What comes with the language, in words: what an editor shows of a method or of a
# function that no program declares. `src/builtins.rs` has the same lists.
import "./types.zs"
import "./natives.zs"
import "./library.zs"

# What each name takes and gives, what it does, and the name alone. `lists` has the
# numbers of those that go together.
struct Docs
  shows: String[]
  texts: String[]
  names: String[]
  lists: Hash<String, Int[]>
end

def no_docs -> Docs
  Docs.new([], [], [], {})
end

def all_docs -> Docs
  d = no_docs()
  list = ""
  for line in _DOCS.lines
    if line.starts_with?("[")
      list = line.replace("[", "").replace("]", "")
      d.lists[list] = []
      next
    end
    parts = line.split(" :: ")
    d.lists[list].push(d.names.length)
    d.shows.push(parts[0])
    d.texts.push(parts[1])
    d.names.push(parts[0].split("(")[0].split(" ")[0])
  end
  d
end

# The numbers of what some lists have, separated by spaces.
def docs_of(d: Docs, lists: String) -> Int[]
  let out: Int[] = []
  for list in lists.split(" ")
    next if list.empty?

    for i in d.lists[list]
      out.push(i)
    end
  end
  out
end

# The number of a name in some lists, or -1.
def doc_named(d: Docs, lists: String, name: String) -> Int
  for i in docs_of(d, lists)
    return i if d.names[i] == name
  end
  -1
end

# The list of what can be written after `name.`, where `name` is a type that comes with
# the language.
def after_name_of(name: String) -> String
  case name
  when "Math" then return "MATH"
  when "File" then return "FILE"
  when "System" then return "SYSTEM"
  when "GPU" then return "GPU"
  when "JSON" then return "JSON"
  when "Array" then return "NEW_ARRAY"
  when "Float32x8", "Floatx4" then return "NEW_LANES"
  end
  return "PACKED" if packed_ty(name) >= 0

  ""
end

def _struct?(t: Types, ty: Int) -> Bool
  return false if ty < 0

  match t.forms[ty]
    TyForm.Struct(_) => true,
    _ => false,
  end
end

# The methods that a value of this type has without a declaration.
def docs_of_type(d: Docs, t: Types, ty: Int, of_enum: Bool) -> Int[]
  return docs_of(d, "ABSENT") if opt?(t, ty)

  lists = ""
  if array_ty?(t, ty)
    of = item_ty(t, ty)
    lists = "ARRAY"
    lists = "ARRAY NUMBERS NOT_BYTES" if number_ty?(of)
    lists = "ARRAY NUMBERS NOT_BYTES VECTORS" if of == FLOAT or of == FLOAT32
    lists = "ARRAY NUMBERS BYTES" if of == BYTE
    lists = "ARRAY TEXTS" if of == STR
  elsif hash_ty?(t, ty)
    lists = "HASH"
  elsif _struct?(t, ty)
    lists = "STRUCT"
    lists = "ENUM" if of_enum
  elsif lanes_ty?(ty)
    lists = "LANES"
  elsif ty == STR
    return docs_of(d, "TEXT")
  elsif ty == FLOAT
    lists = "NUMBER FLOAT TO_F32"
  elsif ty == FLOAT32 or ty == FLOAT16
    lists = "NUMBER FLOAT TO_F"
  elsif ty == INT
    lists = "NUMBER INT"
  elsif number_ty?(ty)
    lists = "NUMBER INT TO_I"
  elsif ty != BOOL
    return []
  end
  out = docs_of(d, lists)
  for i in docs_of(d, "ANY")
    out.push(i) unless out.any? { |j| d.names[j] == d.names[i] }
  end
  out
end

# The method `name` of a value of this type, by any of its names, or -1.
def doc_of_method(d: Docs, t: Types, natives: Native[], ty: Int, of_enum: Bool, name: String) -> Int
  usual = name
  if array_ty?(t, ty)
    usual = "includes?" if name == "include?" or name == "contains?" or name == "contains"
    usual = "filter" if name == "select"
  elsif ty == STR
    for n in natives
      if n.table == "TEXT" and n.names.includes?(name)
        usual = n.names[0]
        break
      end
    end
  end
  for i in docs_of_type(d, t, ty, of_enum)
    return i if d.names[i] == usual
  end
  more = "ANY"
  more = "INT FLOAT TO_F TO_F32 TO_I" if number_ty?(ty)
  doc_named(d, more, usual)
end

const _DOCS = "[FUNCTIONS]
print(a, b, …) :: Writes the values separated by spaces, then a new line.
len(x) -> Int :: The length of an array, of a hash or of a text.
swap(xs: T[], i: Int, j: Int) :: Exchanges two elements of an array.
int(x) -> Int :: The number that a text is, or a number without what follows its point. Fails if the text is anything else.
float(x) -> Float :: The number that a text is, or an integer as a float. Fails if the text is anything else.
clock() -> Float :: Seconds, to measure a duration.
exit(code: Int) :: Ends the program at once, and leaves `finally` out.
input(question: String) -> String? :: One line of the input, or `nil` when there is no more. The question can be left out.
getenv(name: String) -> String? :: A variable of the environment, or `nil`.
hasenv(name: String) -> Bool :: Is this variable in the environment?
mkdir_p(path: String) :: Makes a folder, and those above it when they are missing.
fn(x) … :: A block, written as an argument: `xs.reduce(fn(sum, x) sum + x, 0)`.
assert(condition: Bool) :: Fails if the condition is false. A last argument can say why it matters, as for all the assertions.
assert_not(condition: Bool) :: Fails if the condition is true.
assert_eq(a, b) :: Fails if they are different. `b` is what is expected.
assert_ne(a, b) :: Fails if they are the same.
assert_null(x) :: Fails if it is a value.
assert_not_null(x) :: Fails if it is `nil`. The lines after it can use the value.
assert_gt(a, b) :: Fails unless `a` is greater than `b`.
assert_lt(a, b) :: Fails unless `a` is less than `b`.
assert_contains(x, part) :: Fails unless the text or the array has this part in it.
assert_hash_has_key(h, key) :: Fails unless the key is in the hash.
assert_raises(part: String) do … end -> String :: Fails unless the block does, with a message that has this part. It gives the message. The part can be left out.
[ARRAY]
length -> Int :: The number of elements.
push(x: T) :: Adds an element at the end.
pop -> T :: Removes the last element and gives it.
empty? -> Bool :: Is there no element?
clear :: Removes all the elements.
first -> T? :: The first element, or `nil` when there is none.
last -> T? :: The last element, or `nil` when there is none.
min -> T? :: The smallest element, or `nil` when there is none.
max -> T? :: The largest element, or `nil` when there is none.
includes?(x: T) -> Bool :: Is this element there?
index_of(x: T) -> Int :: The first place of this element, or -1.
count(x: T) -> Int :: How many times this element is there. With a block, for how many elements it gives `true`.
take(n: Int) -> T[] :: A new array with the `n` first elements.
drop(n: Int) -> T[] :: A new array without the `n` first elements.
slice(from: Int, to: Int) -> T[] :: A new array with the elements from `from` until before `to`, or until the end without it. A negative place counts from the end.
reverse -> T[] :: A new array, from the last element to the first.
join(between: String) -> String :: One text with all the elements.
sort -> T[] :: A sorted copy.
sort_by { |x| … } -> T[] :: A copy in the order of what the block gives: a number, a `Bool` or a text.
each { |x| … } :: Runs the block for each element.
each_with_index { |x, i| … } :: Runs the block for each element, with its index.
map { |x| … } -> U[] :: An array of what the block gives for each element.
filter { |x| … } -> T[] :: An array of the elements for which the block gives `true`.
reduce(fn(acc, x) …, start) -> U :: One value, built from `start` and each element in turn.
find { |x| … } -> T? :: The first element for which the block gives `true`, or `nil`.
any? { |x| … } -> Bool :: Does the block give `true` for one element?
all? { |x| … } -> Bool :: Does the block give `true` for all the elements?
[NUMBERS]
sum :: The sum: a `Float` for floats, an `Int` for integers.
dot(other: T[]) :: The sum of the products, element by element. Both arrays have the same length.
[NOT_BYTES]
to_bytes -> Byte[] :: The bytes of the numbers, as they are in memory. `Float32.from_bytes` reads them.
[BYTES]
to_s -> String :: The text that these bytes are.
[TEXTS]
push_copy(x: String) :: Adds a copy of a text, made where the array lives.
[VECTORS]
load(i: Int) :: The elements from `i` on, as a vector.
store(i: Int, v) :: Writes a vector in place of the elements from `i` on.
[HASH]
length -> Int :: The number of keys.
empty? -> Bool :: Is there no key?
get(key: K) -> V? :: The value of a key, or `nil` when it is missing. `h.get(key, other)` gives `other` instead.
has_key(key: K) -> Bool :: Is the key there?
delete(key: K) :: Removes the key, if it is there.
keys -> K[] :: A new array of the keys.
values -> V[] :: A new array of the values.
each { |key, value| … } :: Runs the block for each key, with its value.
[TEXT]
length -> Int :: The number of characters. It reads the whole text: `bytesize` is known at once.
empty? -> Bool :: Is there nothing in it?
bytesize -> Int :: The number of bytes.
byte(i: Int) -> Int :: One byte.
byteslice(start: Int, count: Int) -> String :: A part of the text, by bytes.
bytes -> Byte[] :: A new array with its bytes.
split(by: String) -> String[] :: What is between the separators. Without an argument, each space is one.
lines -> String[] :: The lines, without what ends them.
chars -> String[] :: The characters.
substring(from: Int, to: Int) -> String :: The characters from `from` until before `to`, or until the end without it. A negative `from` counts from the end.
trim -> String :: The text without the spaces around it.
lstrip -> String :: The text without the spaces on its left.
rstrip -> String :: The text without the spaces on its right.
delete_prefix(start: String) -> String :: The text without this start, if it has it.
delete_suffix(end: String) -> String :: The text without this end, if it has it.
index_of(part: String) -> Int :: The place of a part, counted in characters, or -1.
count(part: String) -> Int :: How many times a part is in it.
includes?(part: String) -> Bool :: Is this part in it?
starts_with?(start: String) -> Bool :: Does it start with this?
ends_with?(end: String) -> Bool :: Does it end with this?
replace(part: String, by: String) -> String :: The text with `by` in place of each `part`.
upcase -> String :: In capital letters.
downcase -> String :: In small letters.
capitalize -> String :: With a capital letter first, and small ones after.
reverse -> String :: From the last character to the first.
lpad(length: Int, with: String) -> String :: The text at the right of `length` characters. Spaces fill the left, or the first character of `with`.
rpad(length: Int, with: String) -> String :: The text at the left of `length` characters. Spaces fill the right, or the first character of `with`.
to_i -> Int :: The integer that the text is, or 0 if it is not a number. `s.to_i(16)` reads another base. `int(s)` fails instead.
to_f -> Float :: The number that the text is, or 0 if it is not one. `float(s)` fails instead.
ord -> Int :: The number of its first character.
[NUMBER]
to_s -> String :: The number as a text. `n.to_s(16)` writes an `Int` in another base.
abs :: The number without its sign.
sqrt :: The square root.
clamp(low, high) :: The number, kept between two others.
pow(n) :: The number to a power. That of an `Int` to an `Int` is an `Int`.
zero? -> Bool :: Is it 0?
positive? -> Bool :: Is it more than 0?
negative? -> Bool :: Is it less than 0?
between?(low, high) -> Bool :: Is it between these two, or one of them?
to_f16 -> Float16 :: The nearest `Float16`.
[INT]
to_f -> Float :: The same number as a `Float`.
to_f32 -> Float32 :: The nearest `Float32`.
to_byte -> Byte :: Its 8 lowest bits, from 0 to 255.
to_i8 -> Int8 :: The same number, from -128 to 127. Fails if it is not one of these.
to_i16 -> Int16 :: The same number, from -32768 to 32767. Fails if it is not one of these.
to_i32 -> Int32 :: The same number in 32 bits. Fails if it does not fit.
chr -> String :: The character that has this number.
gcd(other: Int) -> Int :: The greatest common divisor.
lcm(other: Int) -> Int :: The least common multiple.
even? -> Bool :: Is it even?
odd? -> Bool :: Is it odd?
[FLOAT]
to_i -> Int :: The number without what follows its point.
round -> Int :: The nearest integer, away from 0 when two are as near. `x.round(2)` is a `Float` with 2 digits after its point.
floor -> Int :: The integer below.
ceil -> Int :: The integer above.
nan? -> Bool :: Is it not a number, as `0.0 / 0.0`?
finite? -> Bool :: Is it neither infinite nor `nan`?
infinite? -> Bool :: Is it infinite?
[TO_F32]
to_f32 -> Float32 :: The nearest `Float32`.
[TO_F]
to_f -> Float :: The same number as a `Float`.
[LANES]
sum -> Float :: The sum of the lanes.
min :: The smallest lane.
max :: The largest lane.
abs :: Each lane without its sign.
sqrt :: The square root of each lane.
to_a :: An array of the lanes.
[TO_I]
to_i -> Int :: The same number as an `Int`.
[ENUM]
variant -> String :: The name of its variant.
[STRUCT]
with(field: value) :: A copy with other values for these fields.
[ANY]
to_s -> String :: The value as a text, as `print` shows it.
inspect -> String :: The value as a text, with its texts between quotes.
[ABSENT]
nil? -> Bool :: Is there no value?
[MADE]
new(…) :: A value of this type, from those of its fields: in their order, or by name.
[MATH]
pi -> Float :: 3.141592653589793
e -> Float :: 2.718281828459045
random -> Float :: A number from 0, included, to 1, excluded.
sin(x) -> Float :: The sine of an angle in radians.
cos(x) -> Float :: The cosine of an angle in radians.
tan(x) -> Float :: The tangent of an angle in radians.
asin(x) -> Float :: The angle that has this sine.
acos(x) -> Float :: The angle that has this cosine.
atan(x) -> Float :: The angle that has this tangent.
atan2(y, x) -> Float :: The angle of the point `(x, y)`, from -π to π.
sinh(x) -> Float :: The hyperbolic sine.
cosh(x) -> Float :: The hyperbolic cosine.
tanh(x) -> Float :: The hyperbolic tangent.
exp(x) -> Float :: `e` to the power of `x`.
log(x) -> Float :: The natural logarithm.
log2(x) -> Float :: The logarithm in base 2.
log10(x) -> Float :: The logarithm in base 10.
cbrt(x) -> Float :: The cube root.
hypot(x, y) -> Float :: The length of the vector `(x, y)`.
[FILE]
read(path: String) -> String :: All of a file, as one text.
read_part(path: String, from: Int, count: Int) -> String :: `count` bytes of a file, or fewer at its end.
lines(path: String) -> String[] :: The lines of a file.
write(path: String, content) :: Writes a text or a `Byte[]` in place of what was there.
append(path: String, content) :: Writes a text or a `Byte[]` after what was there.
exists(path: String) -> Bool :: Is there a file or a folder of this name?
is_file(path: String) -> Bool :: Is it a file?
is_dir(path: String) -> Bool :: Is it a folder?
size(path: String) -> Int :: The number of bytes of a file.
glob(pattern: String) -> String[] :: The names that match, in order, as `*.csv`.
delete(path: String) :: Removes a file.
rename(path: String, to: String) :: Gives a file another name, or another place.
copy(path: String, to: String) :: Copies a file.
[SYSTEM]
argv -> String[] :: The arguments of the program.
status(command: String[]) -> Int :: Runs another program, waits for its end and gives its exit code. The first text is its name or its path.
warn(text: String) :: Writes a text on the error output, then a new line.
[GPU]
ready? -> Bool :: Is there a graphics card for the next `gpu for`? If not, the cores will do it.
[JSON]
parse(text: String) -> T :: The value that a JSON text is, in the type that is needed there, or a `Json`.
stringify(x) -> String :: The value as a JSON text, without spaces.
[ANY_JSON]
Null :: `null`.
Bool(value: Bool) :: `true` or `false`.
Int(value: Int) :: A number without a point or an exponent, which fits in an `Int`.
Float(value: Float) :: Any other number.
String(value: String) :: A text.
Array(items: Json[]) :: `[…]`.
Hash(pairs: Hash<String, Json>) :: `{…}`.
[NEW_ARRAY]
new(count: Int, value: T) -> T[] :: An array with `count` times the same value.
[NEW_LANES]
new(x) :: The same number in every lane, or one number for each lane.
[PACKED]
from_bytes(bytes: Byte[]) -> T[] :: The numbers that these bytes are, as `to_bytes` gives them.
[TYPES]
Int :: A signed integer of 64 bits.
Float :: A number of 64 bits, IEEE 754.
Bool :: `true` or `false`.
String :: A text in UTF-8, which cannot change.
Byte :: An integer from 0 to 255.
Hash :: `Hash<String, Int>`: a value for each key.
Json :: A JSON value of any shape, to read in a `match`.
Float32 :: A number of 32 bits, with about 7 digits.
Int8 :: An integer of 8 bits, to store many of them.
Int16 :: An integer of 16 bits, to store many of them.
Int32 :: An integer of 32 bits, to store many of them.
Float16 :: A number of 16 bits, to store many of them.
Float32x8 :: 8 `Float32` that one instruction computes with.
Floatx4 :: 4 `Float` that one instruction computes with.
Fn :: `Fn(Int) -> Int`: a block, which only a parameter can hold.
Void :: What a block gives when it gives nothing.
[OWNERS]
Array :: `Array.new(count, value)`: an array of the same value.
Math :: The functions of mathematics.
File :: Reads and writes files.
System :: What is around the program.
GPU :: The graphics card, for `gpu for`.
JSON :: Reads and writes JSON texts."
