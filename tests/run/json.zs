# `JSON.parse` in the type that is needed, and `JSON.stringify`.
struct Address
  city: String
  zip: Int?
end

struct User
  name: String
  age: Byte
  score: Float
  tags: String[]
  home: Address?
end

enum Shape
  Circle(radius: Float)
  Rect(width: Float, height: Float)
  Empty
end

struct Node
  name: String
  children: Node[]
end

struct Box<T>
  item: T
  more: T[]
end

struct Nothing
end

struct All
  a: Int8
  b: Int16?
  c: Float32
  d: Hash<String, Int[]>
  e: Hash<Int, Bool>
  f: Json
end

def user(text: String) -> User
  JSON.parse(text)
end

def first_of<T>(text: String, other: T) -> T
  let all: T[] = JSON.parse(text)
  all.first ?? other
end

# In any order, with fields that are not known, that come twice or that are nil.
print(user("{\"name\":\"Ada\",\"age\":36,\"score\":1.5,\"tags\":[\"a\",\"b\"],\"home\":{\"city\":\"Paris\",\"zip\":75001}}"))
print(user(" { \"tags\" : [ ] , \"more\" : [1, {\"a\": [null]}], \"score\" : 2 , \"age\" : 1, \"age\" : 255 , \"name\" : \"B\" } "))
print(user("{\"n\\u0061me\":\"C\",\"age\":0,\"score\":-1e2,\"tags\":[],\"home\":null}"))

# Escapes, and characters made of two halves.
let texts: String[] = JSON.parse("[\"\", \"\\\"\\\\\\/\\b\\f\\n\\r\\t\", \"\\u00e9\\u20AC\\ud83c\\udf89\", \"é€🎉\", \"a text that is longer than 16 bytes\\n\"]")
print(texts, texts[2] == "é€🎉")

let shapes: Shape[] = JSON.parse("[{\"Circle\": {\"radius\": 2}}, \"Empty\", {\"Empty\": null}, {\"Rect\": {\"height\": 1.5, \"width\": 3}}]")
print(shapes)
print(JSON.stringify(shapes))

let tree: Node = JSON.parse("{\"name\": \"root\", \"children\": [{\"name\": \"a\", \"children\": []}, {\"children\": [], \"name\": \"b\"}]}")
print(JSON.stringify(tree))
let box: Box<Int?> = JSON.parse("{\"item\": null, \"more\": [1, null]}")
print(box, JSON.stringify(box))
let nothing: Nothing = JSON.parse("{\"a\": 1}")
print(JSON.stringify(nothing), first_of("[4, 5]", 1), first_of("[]", "none"))

let all: All = JSON.parse("{\"a\": -128, \"c\": 0.1, \"d\": {\"x\": [1], \"y\": []}, \"e\": {\"-3\": true}, \"f\": [1, 2.0, {\"k\": \"v\"}]}")
print(all)
text = JSON.stringify(all)
print(text)
let again: All = JSON.parse(text)
print(again == all)

# Without a type, it is a `Json`.
def show(j: Json) -> String
  match j
    Json.Null => "nothing",
    Json.Bool(b) => "bool #{b}",
    Json.Int(n) => "int #{n}",
    Json.Float(x) => "float #{x}",
    Json.String(s) => "text #{s}",
    Json.Array(items) => "(" + items.map { |i| show(i) }.join(", ") + ")",
    Json.Hash(pairs) => pairs.keys.map { |k| k + ": " + show(pairs[k]) }.join("; "),
  end
end

any = JSON.parse("[null, true, 12, 12.0, 1e2, 9223372036854775808, \"é\", {\"a\": {}, \"b\": [[]]}, -0]")
print(show(any))
print(any)
print(JSON.stringify(any))
print(JSON.stringify(Json.Hash({"a": Json.Int(1), "b": Json.Null})))

# `null`, in all the places that accept nil.
let none: Int? = JSON.parse("null")
let some: Int? = JSON.parse(" 5 ")
let or_else: Int = JSON.parse("null") ?? 7
print(none == nil, some ?? 0, or_else, JSON.stringify(none), JSON.stringify(some))

# The type can come from what is around.
n = 1
n = JSON.parse("41")
let xs: Int[] = [JSON.parse("1")]
xs.push(JSON.parse("2"))
let h: Hash<String, Float> = {"a": 0.0}
h["a"] = JSON.parse("0.25")
print(n + 1, xs, h, Address.new(city: JSON.parse("\"Rome\""), zip: JSON.parse("null")))

# Numbers go to the nearest that the type has, and stay whole in 64 bits.
let ends: Int[] = JSON.parse("[9223372036854775807, -9223372036854775808, -0]")
let floats: Float[] = JSON.parse("[0.1, 1E+2, -0.0, 5e-324, 1e400, 123456789012345678901234567890]")
let small: Float32[] = JSON.parse("[0.1, 16777217, 1e39]")
print(ends, JSON.stringify(ends), JSON.stringify([0.0 / 0.0, -1.0 / 0.0]))
print(JSON.stringify(floats), JSON.stringify(small))
print(JSON.stringify("\u{1}\u{7f}\u{1f}") == "\"\\u0001\u{7f}\\u001f\"")

# What is wrong with a text can be caught, and says where it is.
def why(text: String) -> String
  try
    let u: User[] = JSON.parse(text)
    return "#{u.length} users"
  catch e
    return e
  end
end

for t in [
  "[]",
  "[{\"name\": 3}]",
  "[{\"name\": \"a\"}]",
  "[{\"name\": \"a\", \"age\": 256}]",
  "[{\"name\": \"a\", \"age\": 1.0}]",
  "[{\"home\": {\"city\": \"x\", \"zip\": \"75\"}}]",
  "[{\"home\": {\"zip\": 1}}]",
  "[{\"tags\": [\"a\", \"b\", null]}]",
  "[{\"score\": []}]",
  "{}",
  "[\n  {\"age\": 1,\n   \"é\" 2}\n]",
  "[",
]
  print(why(t))
end

deep = "[" * 200 + "]" * 200
print(JSON.stringify(JSON.parse(deep)) == deep, (JSON.parse("[" + deep + "]") rescue Json.Int(1)))

# Each core reads its own text.
lines = ["[1, 2]", "[3]", "[]", "[4, 5, 6]"]
sums = Array.new(lines.length, 0)
parallel for i in 0...lines.length
  let v: Int[] = JSON.parse(lines[i])
  sums[i] = v.sum
end
print(sums)
