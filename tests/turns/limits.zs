# Numbers that stop fitting at some turn of a loop, or just do not.

const LAST = 9223372036854775807

# The condition is computed once more after the last turn, and does not fit.
def to_the_end(from: Int) -> Int
  n = 0
  i = from
  while i + 1 <= LAST
    n += 1
    i += 1
  end
  n
end

def count(start: Int, turns: Int) -> Int
  n = start
  for i in 0...turns
    n += 1 if i % 2 == 0
  end
  n
end

def mix(start: Int, n: Int) -> Int
  h = start
  for i in 0...n
    h = (h * 31 + i) % 1000
  end
  h
end

def squares(from: Int, to: Int) -> Int
  h = 0
  for i in from...to
    h = h ^ (i * i)
  end
  h
end

def total(xs: Int[]) -> Int
  sum = 0
  for x in xs
    sum += x if x > 0
  end
  sum
end

def steps(from: Int) -> Int
  x = from
  n = 0
  while x != 1
    x = if x % 2 == 0
      x / 2
    else
      3 * x + 1
    end
    n += 1
  end
  n
end

def either(c: Bool, a: Int, b: Int) -> Int
  x = 1
  if c
    x = a + b
  else
    x = a * b
  end
  x
end

def both(start: Int, xs: Int[]) -> Int
  n = start
  for x in xs
    if x > 2
      n += 1
    else
      n += 2
    end
  end
  n
end

def try_it(name: String, f: Fn() -> Int)
  try
    print(name, f())
  catch e
    print(name, e)
  end
end

try_it("end") { to_the_end(LAST - 3) }
try_it("count") { count(5, 7) }
try_it("count") { count(LAST - 2, 4) }
try_it("count") { count(LAST - 2, 6) }
try_it("mix") { mix(7, 50) }
try_it("mix") { mix(LAST, 50) }
try_it("squares") { squares(3037000490, 3037000500) }
try_it("squares") { squares(3037000490, 3037000501) }
try_it("total") { total([LAST, -5, 0]) }
try_it("total") { total([LAST, -5, 1]) }
try_it("steps") { steps(27) }
try_it("steps") { steps(LAST) }
try_it("either") { either(true, LAST, 0) }
try_it("either") { either(true, LAST, 1) }
try_it("either") { either(false, LAST, 1) }
try_it("either") { either(false, LAST, 2) }
try_it("both") { both(LAST - 3, [3, 1]) }
try_it("both") { both(LAST - 2, [3, 1]) }
try_it("both") { both(LAST - 1, [3, 3]) }

# What the element had is still there after the error.
def fill(count: Int[], bytes: Int[], by: Int) -> Int
  for b in bytes
    count[b & 7] += by
  end
  count[0]
end

near = [LAST - 2, 5, 0 - LAST, 0, 0, 0, 0, 0]
try_it("fill") { fill(near, [0, 8, 1], 1) }
try_it("fill") { fill(near, [1, 0, 1], 1) }
print(near[0], near[1])
try_it("fill") { fill(near, [2, 2], -1) }
print(near[2])
short = [1, 2]
try_it("fill") { fill(short, [0, 1, 0], 1) }
try_it("fill") { fill(short, [0, 1, 2], 1) }
print(short)

def least(xs: Int[], found: Int[]) -> Int
  for x in xs
    found[x & 3] = x if x < found[x & 3]
  end
  found[0]
end

low = [9, 9, 9]
try_it("least") { least([4, 5, 1, 12], low) }
print(low)
try_it("least") { least([0, 2, 3, 1], low) }
print(low)

# An index that is 7 at most, and arrays of 8, 7 and 0 elements.
def table(marks: Int[], xs: Int[]) -> Int
  sum = 0
  for x in xs
    sum += marks[x & 7]
  end
  sum
end

try_it("table") { table([1, 2, 3, 4, 5, 6, 7, 8], [7, 15, 0]) }
try_it("table") { table([1, 2, 3, 4, 5, 6, 7], [6, 14, 0]) }
try_it("table") { table([1, 2, 3, 4, 5, 6, 7], [6, 7, 0]) }

# The second part of a condition is computed too early only if it can be.
def after(xs: Int[], at: Int[]) -> Int
  n = 0
  for i in 0...at.length
    k = at[i]
    n += 1 if k < xs.length and xs[k] > 2
    n += 10 if k >= xs.length or xs[k] == 1
    n += 100 if i > 1 and at[i - 2] == 0
  end
  n
end

try_it("after") { after([1, 2, 3], [0, 1, 2, 3, 900]) }
try_it("after") { after([1, 2, 3], [0, 1, 2, -1]) }

# Which of the two places says that it is wrong.
def twice(xs: Int[], i: Int) -> Int
  xs[i * 2] = xs[i * 2] + 1
  xs[i * 2]
end

try_it("twice") { twice([1, 2, 3], 1) }
try_it("twice") { twice([1, 2, 3], 2) }
try_it("twice") { twice([1, 2, 3], LAST) }
