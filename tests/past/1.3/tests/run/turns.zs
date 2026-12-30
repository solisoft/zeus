# What a loop checks once for all its turns, at the places where it may not.

def by_threes(xs: Int[], from: Int) -> Int
  sum = 0
  i = from
  while i + 3 <= xs.length
    sum += xs[i] * 100 + xs[i + 1] * 10 + xs[i + 2]
    i += 3
  end
  sum
end

# The last index is past the end only for some lengths.
def by_twos(xs: Int[]) -> Int
  sum = 0
  i = 0
  while i < xs.length
    sum += xs[i] - xs[i + 1]
    i += 2
  end
  sum
end

def down(xs: Int[], from: Int, by: Int) -> Int
  sum = 0
  i = from
  while i > 0
    i -= by
    sum = sum * 10 + xs[i]
  end
  sum
end

# Both are the same array, so its length moves too.
def double(xs: Int[], out: Int[]) -> Int
  i = 0
  while i < xs.length
    out.push(xs[i] * 2)
    throw "without end" if out.length > 40
    i += 1
  end
  out.length
end

def twice(a: Int[], b: Int[], n: Int)
  for i in 0...n
    a.push(i)
    b.push(-i)
  end
end

def add_all(xs: Int[], out: Int[]) -> Int
  for x in xs
    out.push(x + 1)
    throw "without end" if out.length > 40
  end
  out.length
end

def flip(xs: Int[], n: Int)
  for i in 0...n / 2
    swap(xs, i, n - 1 - i)
  end
end

# What was done before the error stays.
def fill(xs: Int[], n: Int)
  i = 0
  while i < n
    xs[i] = i * i
    i += 1
  end
end

def try_it(name: String, f: Fn() -> Int)
  try
    print(name, f())
  catch e
    print(name, e)
  end
end

xs = [1, 2, 3, 4, 5, 6, 7]
try_it("threes") { by_threes(xs, 0) }
try_it("threes") { by_threes(xs, 1) }
try_it("threes") { by_threes(xs, -1) }
try_it("threes") { by_threes(xs, 90) }
try_it("twos") { by_twos([9, 1, 9, 2]) }
try_it("twos") { by_twos(xs) }
try_it("down") { down(xs, 7, 1) }
try_it("down") { down(xs, 7, 3) }
try_it("down") { down(xs, 6, 3) }
try_it("down") { down(xs, 8, 1) }

let out: Int[] = []
try_it("double") { double(xs, out) }
print(out)
try_it("double") { double(out, out) }
print(out.length)
same = [1, 2]
try_it("add") { add_all(same, same) }
twice(same, same, 3)
print(same.length, same.slice(-6, same.length))
twice(xs, same, 2)
print(xs, same.length)
flip(xs, 9)
print(xs)
try_it("flip") do
  flip(xs, 12)
  0
end
print(xs)
try_it("fill") do
  fill(xs, 20)
  0
end
print(xs)
