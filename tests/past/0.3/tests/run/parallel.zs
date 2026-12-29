struct Point
  x: Float
  y: Float
end

struct Grid
  cells: Int[]
  name: String
end

def collatz(n: Int) -> Int
  steps = 0
  while n > 1
    if n % 2 == 0
      n /= 2
    else
      n = 3 * n + 1
    end
    steps += 1
  end
  steps
end

def fib(n: Int) -> Int
  return n if n < 2

  fib(n - 1) + fib(n - 2)
end

# A turn allocates: arrays, text and hashes of its own.
def busy(i: Int, words: String[], counts: Hash<String, Int>) -> Int
  let seen: Hash<String, Int> = {}
  for w in words
    seen["#{w}#{i % 3}"] = seen.get(w, 0) + counts[w]
  end
  seen.values.sum + "#{i}".length
end

def doubled(xs: Int[]) -> Int[]
  out = Array.new(xs.length, 0)
  parallel for i in 0...xs.length
    out[i] = xs[i] * 2
  end
  out
end

def filled<T>(n: Int, x: T, f: Fn(T) -> T) -> T[]
  first = f(x)
  out = Array.new(n, x)
  parallel for i in 0...n
    out[i] = first
  end
  out
end

n = 3000
steps = Array.new(n, 0)
parallel for i in 0...n
  steps[i] = collatz(i + 1)
end
same = true
for i in 0...n
  same = false if steps[i] != collatz(i + 1)
end
print(same, steps.sum, steps[26])

# The other forms of a range, and the ones without a turn.
marks = Array.new(10, 0)
parallel for i in 3..5
  marks[i] = i
end
parallel for i in 7...9
  marks[i] = i
end
parallel for i in 5...5
  marks[i] = 100
end
parallel for i in 5..4
  marks[i] = 100
end
print(marks.reduce(fn(t, m) "#{t}#{m} ", ""))
low = -4
parallel for i in low..-1
  assert(i < 0)
end

# The last numbers there are.
def tail(xs: Int[], from: Int, to: Int) -> Int
  n = 0
  for i in from..to
    n += xs[i] if i < xs.length
    n += 1
  end
  n
end

last = 9223372036854775807
print(tail(marks, last - 1, last), tail(marks, 3, 5))
parallel for i in last - 2000..last
  assert(i > 0)
end

# Its own elements can be read again, and `next` ends a turn.
parallel for i in 0...marks.length
  next if i % 2 == 0
  marks[i] = i * 10
  marks[i] += marks[i] / 10
end
print(marks.reduce(fn(t, m) "#{t}#{m} ", ""))

words = ["a", "bb", "a", "ccc"]
counts = {"a": 1, "bb": 2, "ccc": 3}
sums = Array.new(500, 0)
parallel for i in 0...500
  sums[i] = busy(i, words, counts)
end
print(sums[0], sums[499], sums.sum)

# Structs, one field of an element, and text that lives longer than the loop.
points = Array.new(100, Point.new(x: 0.0, y: 1.0))
labels = Array.new(100, "")
parallel for i in 0...100
  points[i].x = i.to_f
  labels[i] = words[i % 4]
end
print(points[99].x, points[99].y, labels[6], labels[7])

# A loop inside a parallel one: on an array of the turn, and in a function.
totals = Array.new(20, 0)
parallel for i in 0...20
  mine = Array.new(50, 0)
  parallel for j in 0...50
    mine[j] = i * j
  end
  totals[i] = doubled(mine).sum + fib(10)
end
print(totals[0], totals[19])

# Blocks in a turn, and a hash that only the turn changes.
parallel for i in 0...20
  let h: Hash<Int, Int> = {}
  [1, 2, 3].each { |k| h[k] = k * i }
  totals[i] = h.values.map { |v| v + 1 }.sum
end
print(totals[0], totals[19])

# What a turn changes in an array that does not come from outside is its own.
grid = Grid.new(cells: [4, 5, 6], name: "grid")
parallel for i in 0...3
  copy = grid.cells.map { |c| c }
  copy[0] = 100
  copy.push(i)
  totals[i] = copy.sum + grid.name.length + grid.cells[i]
end
print(totals[0], totals[2], grid.cells.sum)

print(filled(5, 2.5) { |x| x * 2.0 }.sum, filled(3, "z") { |x| x + x }[2])

# The turns use the same array twice when they only read it.
def both(out: Int[], a: Int[], b: Int[])
  parallel for i in 0...out.length
    out[i] = a[i] + b[b.length - 1 - i]
  end
end

three = [1, 2, 3]
both(marks, doubled(marks), doubled(marks))
print(marks[0], marks[9])
both(totals, Array.new(20, 1), Array.new(20, 2))
print(totals.sum, three.sum)

# `parallel` is a name like any other elsewhere.
parallel = 3
print(parallel)
