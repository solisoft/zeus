# Blocks and the types of Zeus, and values that may leave an arena.
struct Item
  name: String
  small: Float32
  on: Bool
  code: Byte
end

def id(f: Fn() -> Int[][]) -> Int[][]
  f()
end

def give(f: Fn(Int[]) -> Void)
  a = [1]
  arena
    f(a)
  end
  f([2])
end

def build(f: Fn(Int) -> Int[]) -> Int[]
  arena
    print(f(3)[0])
  end
  f(4)
end

def down(n: Int, f: Fn(Int) -> Void)
  f(n)
  arena
    down(n - 1, f) if n > 0
  end
end

def text(xs: Int[]) -> String
  xs.reduce(fn(all, x) "#{all}#{x} ", "")
end

# The order of every kind of key.
let singles: Float32[] = [2.5, -1.5, 0.25]
print(text(singles.sort.map { |x| (x * 4).to_i }))
print(text("banana".bytes.sort.map { |b| b.to_i }))
print(text([3, 1, 2].sort_by { |x| x != 1 }))
print(["b", "", "a\0", "a", "abcdefghi", "abcdefgh", "abcdefgha"].sort.reduce(fn(all, w) "#{all}|#{w.bytesize}", ""))
nan = 0.0 / 0.0
print([nan, 2.0, -1.0 / 0.0, nan, -3.0].sort.reduce(fn(all, x) "#{all}#{x == x} ", ""))
xs = Array.new(1000, 0)
seed = 7
for i in 0...xs.length
  seed = (seed * 1103515245 + 12345) & 0x7fffffff
  xs[i] = seed - 0x3fffffff
end
ys = xs.sort
ordered = true
ys.each_with_index { |y, i| ordered = false if i > 0 and ys[i - 1] > y }
print(ordered, ys.sum == xs.sum, xs[0] == ys[0])
print(text(xs.sort_by { |x| x & 1 }.map { |x| x & 1 }.filter { |x| x == 0 }.sort) == text(xs.filter { |x| x & 1 == 0 }.map { |x| 0 }))

# A type that is known helps the block.
let wide: Float[] = [1, 2].map { |x| x.to_f }
let none: Int[][] = [1, 2].map { |x| [] }
print(wide.sum, none.length, [1.5].reduce(fn(a, x) a + x, 1))

# Long tables are copied from the program.
items = [
  Item.new("a", 0.5, true, 1), Item.new("b", 1.5, false, 2), Item.new("c", 2.5, true, 3), Item.new("d", 3.5, true, 4),
  Item.new("e", 0.5, true, 5), Item.new("f", 1.5, false, 6), Item.new("g", 2.5, true, 7), Item.new("h", 3.5, true, 8),
  Item.new("i", 0.5, true, 9), Item.new("j", 1.5, false, 10), Item.new("k", 2.5, true, 11),
  Item.new("l", 3.5, true, 12), Item.new("m", 0.5, true, 13), Item.new("n", 1.5, false, 14),
  Item.new("o", 2.5, true, 15), Item.new("p", 3.5, true, 255)
]
print(items.filter { |i| i.on }.sort_by { |i| -i.small }.map { |i| i.name }.reduce(fn(a, n) a + n, ""))
print(items[15].code, items.map { |i| i.small }.sum)
items[0] = items[1]
print(items[0].name, items[2].name)

# Values that a block keeps live long enough.
let kept: Int[][] = []
give() { |x| kept.push(x) }
print(kept[0][0], kept[1][0])
print(build() { |n| [n, n] }.length)
let seen: Int[] = []
down(3) { |n| seen.push(n) }
print(text(seen))
arena
  rows = id() { [[1]] }
  rows.push([2])
  print(rows[1][0])
end
