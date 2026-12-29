# Generic functions, written as in Soli.
struct Item
  name: String
  price: Float
end

def largest<T>(xs: T[]) -> T
  best = xs[0]
  for x in xs
    best = x if x > best
  end
  best
end

def first_or<T>(xs: T[], other: T) -> T
  if xs.length > 0
    xs[0]
  else
    other
  end
end

def apply_all<T, U>(xs: T[], f: Fn(T) -> U) -> U[]
  xs.map { |x| f(x) }
end

def index_of<T>(xs: T[], wanted: T) -> Int
  for i in 0...xs.length
    return i if xs[i] == wanted
  end
  -1
end

def best_by<T>(xs: T[], score: Fn(T) -> Float) -> T
  best = xs[0]
  for x in xs
    best = x if score(x) > score(best)
  end
  best
end

def reversed<T>(xs: T[]) -> T[]
  let out: T[] = []
  i = xs.length - 1
  while i >= 0
    out.push(xs[i])
    i -= 1
  end
  out
end

def top<T>(xs: T[], n: Int) -> T[]
  let out: T[] = []
  sorted = reversed(xs.sort)
  for i in 0...n
    out.push(sorted[i])
  end
  out
end

def count<K, V>(h: Hash<K, V>, ok: Fn(V) -> Bool) -> Int
  n = 0
  h.each do |k, v|
    n += 1 if ok(v)
  end
  n
end

def same?<T>(a: T, b: T) -> Bool
  a == b
end

def depth<T>(xs: T[], n: Int) -> Int
  return n if n >= xs.length

  depth(xs, n + 1)
end

print(largest([3, 9, 2]), largest([1.5, 0.5]), largest(["fig", "pear", "apple"]))
let none: String[] = []
print(first_or(none, "nothing"), first_or([7], 0), first_or([2.5], 1))
print(apply_all([1, 2, 3]) { |x| x.to_f / 2.0 }.reduce(fn(a, x) a + x, 0.0))
print(apply_all(["a", "bcd"]) { |w| w.length }.reduce(fn(a, x) a * 10 + x, 0))
print(index_of(["a", "b"], "b"), index_of([1, 2], 5))
items = [Item.new("pen", 2.5), Item.new("book", 12.0), Item.new("cup", 7.5)]
print(best_by(items) { |i| i.price }.name, best_by(["a", "abc"], fn(w) w.length.to_f))
print(reversed(items)[0].name, reversed([1, 2, 3])[0])
print(top([4, 8, 1, 9], 2).reduce(fn(a, x) "#{a}#{x} ", ""), top(["x", "z", "y"], 1)[0])
print(count({"a": 1, "b": 5, "c": 7}) { |v| v > 4 })
print(same?(1, 1), same?("a", "b"), same?(2.0, 2))
print(depth([true, false], 0))
print(largest(apply_all([1, 2]) { |x| [x, x * 10] }.map { |r| r[1] }))
