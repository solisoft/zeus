# Indexes that advance with a loop are checked before it, once. The answers, and
# the turn where a wrong one stops the program, are those of a check at each turn.
struct Grid
  data: Int[]
  width: Int
end

def blur(g: Grid, out: Int[])
  height = g.data.length / g.width
  for y in 1...height - 1
    for x in 1...g.width - 1
      at = y * g.width + x
      out[at] = g.data[at - 1] + g.data[at + 1] + g.data[at - g.width] + g.data[at + g.width]
    end
  end
end

def backwards(xs: Int[]) -> Int
  sum = 0
  for i in 0...xs.length
    sum = sum * 3 + xs[xs.length - 1 - i]
  end
  sum
end

# The index is the one of the turn before.
def late(xs: Int[]) -> Int
  sum = 0
  at = 0
  for i in 0...xs.length
    sum += xs[at] * i
    at = i
  end
  sum
end

# Only the turns that reach an index count.
def careful(xs: Int[]) -> Int
  sum = 0
  for i in 0..xs.length
    sum += xs[i - 1] if i > 0
    next if i + 1 >= xs.length

    sum += xs[i + 1] * 10
  end
  sum
end

# The numbers on the way do not fit, or only just.
def far(xs: Int[], from: Int) -> Int
  sum = 0
  for i in from...from + 3
    sum += xs[i - from]
  end
  sum
end

def grows(xs: Int[])
  for i in 0...3
    xs.push(xs[i + 1] + 1)
  end
end

g = Grid.new(data: Array.new(20, 0), width: 5)
for i in 0...20
  g.data[i] = i * i
end
out = Array.new(20, 0)
blur(g, out)
for y in 0...4
  print(out[y * 5], out[y * 5 + 1], out[y * 5 + 2], out[y * 5 + 3], out[y * 5 + 4])
end
let xs: Int[] = [1, 2, 3, 4]
print(backwards(xs), late(xs), careful(xs))
print(far(xs, 0), far(xs, 9223372036854775804), far(xs, -9223372036854775807))
grows(xs)
print(xs.length, xs[4], xs[5], xs[6])
