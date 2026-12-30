# Loops that cannot fail once they have started: the cores look at their ends
# first, and the program sends the next one to the card without waiting for this
# one. `tests/suite.rs` runs this program on a card too.
def blur(out: Float32[], xs: Float32[], width: Int, height: Int)
  gpu for y in 1...height - 1
    for x in 1...width - 1
      at = y * width + x
      sum = xs[at - 1] + xs[at + 1] + xs[at - width] + xs[at + width]
      out[at] = sum * 0.25
    end
  end
end

def weigh(out: Float32[], xs: Float32[], start: Int, width: Int, count: Int)
  gpu for i in 0...count
    let sum: Float32 = 0
    for j in 0...width
      sum += xs[start + j] * 0.5
    end
    out[i] = sum
  end
end

def up_to(out: Float32[], xs: Float32[], ends: Int[], count: Int)
  gpu for i in 0...count
    let sum: Float32 = 0
    for j in 0...ends[i]
      sum += xs[j]
    end
    out[i] = sum
  end
end

def total(xs: Float32[]) -> Float
  sum = 0.0
  for x in xs
    sum += x
  end
  sum
end

# More loops than what waits at once, each one after the answer of the last.
width = 64
let a: Float32[] = Array.new(width * width, 0)
let b: Float32[] = Array.new(width * width, 0)
for i in 0...width
  a[i] = i
  b[i] = i
end
for i in 0...50
  blur(b, a, width, width)
  blur(a, b, width, width)
end
print(total(a), total(b))

# The cores write between two of them, and some arrays are only there for one.
for i in 0...6
  let short: Float32[] = Array.new(100, 0)
  weigh(short, a, i, 64, 100)
  a[i] = short[99] + 1
  weigh(short, a, 0, 32, 50)
  blur(b, a, width, width)
  print(short[0], short[99])
end

# The same loop with more to do each time.
let ones: Float32[] = Array.new(4000, 1)
let sums: Float32[] = Array.new(300, 0)
for size in [1, 2, 3, 40, 4000, 1, 0, 4000]
  weigh(sums, ones, 0, size, 300)
  weigh(sums, ones, 0, size, 200)
  print(sums[0], sums[299])
end

# How long a turn takes is in an array.
ends = [0, 3, 4000, 1]
up_to(sums, ones, ends, 4)
up_to(sums, ones, ends, 4)
print(sums[0], sums[1], sums[2], sums[3])

# An end that is not in the array: what was done before is there.
weigh(sums, ones, 0, 10, 300)
try
  weigh(sums, ones, 3991, 10, 300)
catch e
  print(e)
end
print(sums[7])
try
  weigh(sums, ones, 0, 20, 301)
catch e
  print(e)
end
print(sums[299], total(ones))
weigh(sums, ones, 3990, 10, 0)
weigh(sums, ones, 4000, 0, 300)
print(sums[0])
