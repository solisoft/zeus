# Loops for the graphics card. Without one, the cores run them: the answer is
# the same. `tests/suite.rs` runs this program on a card too.
struct Point
  x: Float32
  y: Float32
end

def far(p: Point) -> Float32
  (p.x * p.x + p.y * p.y).sqrt
end

def peak(xs: Float32[], from: Int, n: Int) -> Float32
  best = xs[from]
  for i in from...from + n
    best = xs[i] if xs[i] > best
  end
  best
end

def scale(xs: Float32[], by: Float32)
  gpu for i in 0...xs.length
    xs[i] = xs[i] * by
  end
end

# The two arrays change places after each step, and stay on the card.
def steps(a: Float32[], count: Int) -> Float32[]
  now = a
  let after: Float32[] = Array.new(a.length, 0)
  for s in 0...count
    gpu for i in 0...a.length
      after[i] = now[i] + now[(i + 1) % a.length] / 2
    end
    before = now
    now = after
    after = before
  end
  now
end

def product(a: Float32[], b: Float32[], n: Int) -> Float32[]
  let c: Float32[] = Array.new(n * n, 0)
  gpu for i in 0...n
    for j in 0...n
      let sum: Float32 = 0
      for k in 0...n
        sum += a[i * n + k] * b[k * n + j]
      end
      c[i * n + j] = sum
    end
  end
  c
end

let xs: Float32[] = Array.new(1000, 1)
scale(xs, 2)
scale(xs, 3)
print(xs[0], xs[999])
# The cores write an element between two loops.
xs[5] = 100
scale(xs, 2)
print(xs[4], xs[5])
ys = steps(xs, 3)
print(ys[0], ys[5], peak(ys, 0, 1000))
print(product([1, 2, 3, 4], [5, 6, 7, 8], 2))

# Every kind of array.
let bytes: Byte[] = Array.new(10, 250)
let ints: Int[] = Array.new(10, 0)
let flags: Bool[] = Array.new(10, false)
let shorts: Int16[] = Array.new(10, 0)
let tiny: Int8[] = Array.new(10, -100)
let middle: Int32[] = Array.new(10, 7)
let halves: Float16[] = Array.new(10, 0)
gpu for i in 0...10
  bytes[i] = (bytes[i] + i).to_byte
  ints[i] = i * i - 50
  flags[i] = i.even?
  shorts[i] = (-i * 3).to_i16
  tiny[i] = (tiny[i] + i).to_i8
  middle[i] = (middle[i] * 1_000_000 * i).to_i32
  halves[i] = (i.to_f32 / 4).to_f16
end
print(bytes, ints, flags)
print(shorts, tiny, middle, halves)

# What a turn can do.
gpu for i in 0...10
  p = Point.new(x: i.to_f32, y: ints[i].to_f32)
  xs[i] = far(p.with(y: 0)) if flags[i] and bytes[i] < 10
  next if i > 6

  k = 0
  while k < i
    k += 2
    break if k > 4
  end
  ints[i] = k + shorts[i] + (halves[i] * 4).round
end
print(xs.slice(0, 10).map { |x| x.round }, ints)

# Totals.
sum = 0
let small: Float32 = 9
gpu for i in 0...100_000
  sum += i % 7
  small = [small, (i - 500).abs.to_f32 + 0.5].min
end
print(sum, small)

# What the card cannot compute, the cores do: numbers of more than 32 bits.
gpu for i in 0...10
  ints[i] = ints[i] * 1_000_000_000
end
print(ints)
gpu for i in 0...10
  ints[i] = ints[i] / 1_000_000_000
end
print(ints)

# An error is the one of the cores, with its place.
try
  gpu for i in 0...10
    ints[i] = shorts[i + 1]
  end
catch e
  print(e)
end
gpu for i in 5...5
  ints[i] = 100 / (i - 5)
end
gpu for i in 3..5
  ints[i] = i
end
print(ints[3], ints[4], ints[5])
