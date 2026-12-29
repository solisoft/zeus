struct Person
  name: String
  age: Int?
  note: String?
end

struct Node
  value: Int
  next: Int?
end

def twice(n: Int) -> Int?
  return nil if n < 0

  n * 2
end

def length(text: String?) -> Int
  return 0 if text == nil

  text.length
end

def or_zero(x: Int?) -> Int
  if x.nil?
    0
  else
    x + 1
  end
end

def largest(xs: Int[]) -> Int?
  let best: Int? = nil
  for x in xs
    best = x if best == nil or x > best
  end
  best
end

def total(xs: Int?[]) -> Int
  sum = 0
  for x in xs
    next if x == nil

    sum += x
  end
  sum
end

def chain(nodes: Node[], first: Int?) -> Int
  sum = 0
  at = first
  while at != nil
    node = nodes[at]
    sum += node.value
    at = node.next
  end
  sum
end

def pick<T>(x: T?, other: T) -> T
  x ?? other
end

# A test, then the value.
let x: Int? = twice(3)
print(x + 1) if x != nil
unless x == nil
  print(x * 10)
end
print(twice(-1) == nil, twice(-1) != nil, twice(1).nil?, twice(1) == 2, twice(-1) == 2)
print(twice(1) == twice(1), twice(-1) == twice(-2), twice(1) == twice(-1), twice(4) != twice(5))
print(length(nil), length("abc"), or_zero(nil), or_zero(4))
if x != nil and x > 5
  print("large")
end
y = twice(-4)
if y == nil or y > 100
  print("none")
end

# What replaces nil.
print(twice(-1) ?? 7, twice(4) ?? 7, twice(-1) ?? twice(-2) ?? 3, twice(-1) ?? 1 + 1)
y ??= 5
print(y + 1)
y ??= 6
print(y)

# An assignment tells too.
let z: Int? = nil
z = 3
print(z + 1)
z += 4
print(z)
z = nil
print(z.nil?)

# Arrays, structs and hashes.
print(largest([3, 9, 4]) ?? 0, largest([]) ?? -1)
let xs: Int?[] = [1, nil, 3]
xs.push(nil)
xs.push(5)
xs[1] = 10
print(total(xs), xs.length, xs[3] == nil)
print(xs.map { |v| v ?? 0 }.sum, xs.filter { |v| v != nil }.length)
ann = Person.new(name: "Ann", age: 31)
bob = Person.new(name: "Bob", note: "late")
age = ann.age
print(age + 1) if age != nil
print(ann.note == nil, bob.age.nil?, bob.note ?? "-", ann.note ?? "-")
print(ann.with(note: "new").note ?? "-")
print(chain([Node.new(value: 5, next: 2), Node.new(value: 1), Node.new(value: 7, next: 1)], 0))
ages = {"Ann": 31, "Bob": 45}
print(ages.get("Ann") ?? 0, ages.get("Eve") ?? 0, ages.get("Eve") == nil, ages.get("Eve", 9))

# The first item that a block accepts.
found = [3, 8, 12].find { |n| n > 5 }
if found != nil
  print("found #{found}")
end
print([1, 2].find { |n| n > 5 } == nil, ["a", "bc"].find { |s| s.length == 2 } ?? "")

# Any type.
print(pick(nil, 4), pick(3, 4), pick("a", "b"), pick(twice(-1), 6))
let list: Int[]? = nil
list = [1, 2]
list.push(3)
print(list.sum)
let ok: Bool? = false
print(ok ?? true, ok == false, ok == nil)
