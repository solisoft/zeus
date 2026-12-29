# The function reads an array that its block changes, and the reverse.
def sum_twice(xs: Int[], f: Fn(Int) -> Void) -> Int
  a = 0
  for i in 0...xs.length
    a += xs[i]
    f(i)
    a += xs[i]
  end
  a
end

def pick(xs: Int[], ys: Int[], f: Fn(Int) -> Int[]) -> Int
  let zs = f(0)
  before = xs[0]
  zs[0] = 100
  before + xs[0] + ys[0]
end

def inner(n: Int, f: Fn(Int) -> Int) -> Int
  outer(n) { |x| f(x) + 1 }
end

def outer(n: Int, f: Fn(Int) -> Int) -> Int
  f(n) * 2
end

def down(n: Int, f: Fn(Int) -> Void)
  return if n == 0

  f(n)
  down(n - 1, f)
end

def go(f: Fn() -> Int) -> Int
  f() + f()
end

def grow(xs: Int[]) -> Int
  xs.push(0)
  1
end

def shrink(xs: Int[]) -> Int
  xs.pop
end

def longest(words: String[], by: Fn(String) -> Int) -> String
  best = ""
  for w in words
    best = w if by(w) > by(best)
  end
  best
end

xs = [1, 2, 3]
print(sum_twice(xs) { |i| xs[i] = xs[i] * 10 }, xs[0], xs[2])
ys = [7, 8]
print(pick(xs, ys) { |i| xs }, pick(xs, ys, fn(i) ys), pick(xs, ys, fn(i) [1, 2]))
print(inner(3) { |x| x * x }, inner(3, fn(x) inner(x) { |y| y + 1 }))
text = ""
down(4) { |n| text = text + "#{n}" }
print(text)
n = 0
print(go() do
  n = n + 1
  n
end)
print(n)
print(go() do
  n += 5
  n
end)
a = [1, 2, 3]
print(a.map { |x| grow(a) + x }.length, a.length)
b = [1, 2, 3, 4]
print(b.map { |x| shrink(b) + x }.length, b.length)
c = [1, 2, 3, 4]
c.each { |x| c.push(x) }
print(c.length)
c = [1, 2, 3, 4, 5]
c.each { |x| print(x, c.pop) }
print(c.length)
print(longest(["a", "ccc", "bb"]) { |w| w.length }, longest(["a", "ccc", "bb"], fn(w) 0 - w.length) == "")
m = [[3, 1], [2, 9, 4], [0]]
print(m.map { |r| r.sort.reduce(fn(s, x) "#{s}#{x}", "") }.reduce(fn(s, x) "#{s}|#{x}", ""))
print(m.sort_by { |r| r.length }.map { |r| r.length }.reduce(fn(s, x) s * 10 + x, 0))
total = 0
[1, 2, 3].each do |x|
  [10, 20].each do |y|
    next if y == 10
    total += x * y
  end
end
print(total)
if [1, 2].any? { |x| x > 1 }
  print("yes")
end
k = 0
while [k].all? { |x| x < 3 }
  k += 1
end
print(k)
let e: Int[] = []
print(e.any? { |x| x > 0 }, e.all? { |x| x > 0 }, e.map { |x| x + 1 }.length, e.sort.length, e.reduce(fn(a, x) a + x, 9))
