# The turns write after a start that is the same for all of them.
struct Table
  wide: Int
  first: Int
  all: Int[]

  def fill(rows: Int, more: Int)
    wide = @wide
    first = @first
    all = @all
    parallel for i in 0...rows
      for j in 0...wide
        all[first * wide + i * wide + j - more] = i * 10 + j
      end
    end
  end
end

n = 5
s = 2
let xs: Int[] = Array.new(24, 0)
parallel for i in 0...n
  xs[s + i] = i + xs[s + i]
  at = i + s
  xs[at] += 1
end
print(xs)
parallel for i in 1..n
  xs[i - 1] = 7 * i
end
print(xs)

table = Table.new(wide: 4, first: 2, all: xs)
table.fill(3, 1)
print(xs)

# Columns, and rows with a number after them.
gpu for i in 0...n
  for j in 0...3
    xs[s + j * n + i] = i
  end
end
print(xs)
parallel for i in 0...n
  xs[s + i * 4 + 1] = -1
  xs[i * 4 + 2 + s] = -2
end
print(xs)

# The start is outside of the array: it is still an error.
try
  parallel for i in 0...n
    xs[i - s] = 1
  end
catch e
  print(e)
end
