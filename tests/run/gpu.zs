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

# A picture: four elements for each column.
def paint(pixels: Byte[], width: Int)
  gpu for row in 0...pixels.length / 4 / width
    for column in 0...width
      at = (row * width + column) * 4
      for c in 0...3
        pixels[at + c] = (column * 10 + c).to_byte
      end
      pixels[at + 3] = row.to_byte
    end
  end
end

# What comes after the sum is not the same for all the columns.
def near(a: Int[], b: Float32[], out: Float32[], n: Int)
  gpu for i in 0...n
    for j in 0...n
      whole = 0
      let sum: Float32 = j.to_f32
      for k in 0...n
        whole += a[k * n + j]
        sum += b[i * n + k]
      end
      next if i == j

      sum = -sum if whole.odd?
      out[i * n + j] = sum
    end
  end
end

def smooth(b: Float32[], out: Float32[], n: Int)
  gpu for i in 0...n
    for j in 0...n
      let sum: Float32 = 0
      for k in 0...n
        sum += b[i * n + k] * b[k * n + j]
      end
      next if i == j

      sum = sum / 2 if sum > 10
      out[(i * n + j) * 2 + 1] = sum
      out[(i * n + j) * 2] = j.to_f32
    end
  end
end

# The numbers of a struct from outside go there one by one.
struct Lamp
  name: String
  at: Point
  on: Bool
  steps: Int
end

def lit(lamp: Lamp, from: Point, out: Float32[])
  gpu for i in 0...out.length
    p = from.with(x: i.to_f32)
    out[i] = far(lamp.at) + far(p) * lamp.at.y + lamp.steps
    out[i] = 0 if i == 2 and lamp.on
  end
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
let pixels: Byte[] = Array.new(2 * 3 * 4, 0)
paint(pixels, 3)
print(pixels)
let table: Float32[] = [1, 2, 3, 4, 5, 6, 7, 8, 9]
let out: Float32[] = Array.new(18, -1)
near([1, 2, 3, 4, 5, 6, 7, 8, 10], table, out, 3)
print(out)
smooth(table, out, 3)
print(out)
lit(Lamp.new(name: "sun", at: Point.new(x: 3, y: 4), on: true, steps: 7), Point.new(x: 9, y: 0), table)
print(table)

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

# A loop on an array, with its index, whose lines call a function.
def half(x: Float32) -> Float32
  x / 2
end

def weigh(xs: Float32[], out: Float32[])
  gpu for i in 0...out.length
    let sum: Float32 = 0
    xs.each_with_index do |x, k|
      next if k % 3 == 1

      sum += half(x) * (k + i).to_f32
    end
    out[i] = sum
  end
end

let twenty: Float32[] = Array.new(20, 1.5)
let many: Float32[] = Array.new(100, 0)
weigh(twenty, many)
print(many[0], many[99])

# Arrays that are gone when the next ones take their place.
def rounds(xs: Float32[], count: Int) -> Float
  total = 0.0
  for round in 0...count
    gpu for i in 0...xs.length
      xs[i] += round.to_f32
    end
    arena
      for k in 0...3
        let fresh: Float32[] = Array.new(70_000 * (k + 1), 2)
        for m in 0...2
          total += fresh[m].to_f + fresh[fresh.length - 1].to_f
        end
      end
    end
    arena
      let big: Float32[] = Array.new(xs.length * 3 + round * 5000, 0)
      gpu for i in 0...big.length
        big[i] = (i + round).to_f32
      end
      gpu for i in 0...xs.length
        xs[i] += big[i * 3]
      end
      total += big[big.length - 1].to_f if round % 2 == 0
    end
  end
  total
end

let own: Float32[] = Array.new(9000, 1)
print(rounds(own, 6), own[8999])
