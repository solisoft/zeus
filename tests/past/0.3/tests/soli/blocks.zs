# Blocks, written as in Soli: both print the same.
struct Item
  name: String
  price: Float
end

def apply(n: Int, f: Fn(Int) -> Int) -> Int
  f(f(n))
end

def keep(xs: Int[], ok: Fn(Int) -> Bool) -> Int[]
  xs.filter { |x| ok(x) }
end

def both(xs: Int[], f: Fn(Int) -> Int) -> Int[]
  xs.map(f)
end

def tell(from: Int, to: Int, f: Fn(Int, String) -> Void)
  for i in from..to
    f(i, "no. #{i}")
  end
end

def even?(n: Int) -> Bool
  n % 2 == 0
end

def double(n: Int) -> Int
  n * 2
end

def show(xs: Int[])
  text = xs.reduce(fn(all, x) all + "#{x} ", "")
  print(text)
end

xs = [5, 3, 8, 1, 4]
show(xs.map { |x| x * 2 })
show(xs.map do |x|
  y = x + 1
  y * y
end)
show(xs.filter { |x| x > 3 })
show(xs.sort)
show(xs.sort_by { |x| -x })
show(xs.filter { |x| x > 1 }.map { |x| x * 10 }.sort_by { |x| -x })
print(xs.any? { |x| x == 8 }, xs.any? { |x| x == 9 }, xs.all? { |x| x > 0 }, xs.all? { |x| x > 1 })
print(xs.reduce(fn(sum, x) sum + x, 0), [1.5, 2.5].reduce(fn(a, x) a + x, 0))
print(xs.map { |x| x.to_f / 2.0 }.reduce(fn(most, x) { most + x }, 0.0))

# A block that has several lines, or several ways to its value.
show(xs.map { |x|
  y = x * 100
  y + 1
})
words = xs.map { |x|
  if x > 4
    "big"
  elsif x > 1
    "small"
  else
    "one"
  end
}
words.each_with_index do |word, i|
  print(i, word)
end
xs.each { |x| print("each", x) if x > 4 }

# The variables around a block are there inside.
limit = 4
seen = 0
high = xs.filter do |x|
  seen += 1
  x >= limit
end
print(high.length, seen)
rows = xs.map { |x| xs.map { |y| x * y } }
print(rows.length, rows[1][2], rows.map { |r| r.reduce(fn(a, b) a + b, 0) }.reduce(fn(a, b) a + b, 0))

# Text, and structs.
print(["pear", "fig", "apple", "fig"].sort.reduce(fn(a, w) a + w + ",", ""))
fruits = [Item.new("pear", 2.5), Item.new("fig", 0.5), Item.new("apple", 1.5), Item.new("date", 0.5)]
fruits.sort_by { |f| f.price }.each { |f| print(f.name, f.price) }
print(fruits.sort_by { |f| f.name }.map { |f| f.name }.reduce(fn(a, w) "#{a} #{w}", ">"))
print("#{fruits.filter { |f| f.price > 1.0 }.length} dear ones")

# Functions of the program that take a block.
print(apply(3) { |x| x * x }, apply(3, fn(x) x + limit), apply(3, fn(x) { x - 1 }), apply(3, double))
show(keep(xs) { |x| x > 2 })
show(keep(xs, even?))
show(both(xs) { |x| x + limit })
total = 0
tell(1, 3) do |i, text|
  total += i
  print(text, total)
end
print(total)
