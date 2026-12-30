# What the graphics card reads by two or writes by four, loops whose size
# changes from one time to the next, and loops too small for tiles.

def sums(out: Float32[], xs: Float16[], ys: Int16[], rows: Int, wide: Int, start: Int)
  gpu for i in 0...rows
    let sum: Float32 = 0
    from = i * wide + start
    for k in 0...wide
      sum += xs[from + k] * xs[i + k] + ys[k + start]
    end
    out[i] = sum
  end
end

def small(near: Int8[], low: Byte[], xs: Float16[], rows: Int)
  gpu for i in 0...rows
    for k in 0...32
      near[i * 32 + k] = (xs[i * 32 + k] * 2).round.to_i8
    end
    for k in 4...12
      x = i * k
      low[i * 16 + k] = (x % 256).to_byte
    end
  end
end

# One that reads what it writes, and one that does not start a word.
def in_order(near: Int8[], other: Int8[], rows: Int)
  gpu for i in 0...rows
    for k in 0...8
      near[i * 32 + k] = ((near[i * 32 + k] + k) % 100).to_i8
    end
    for k in 0...8
      other[i * 32 + k + 1] = k.to_i8
    end
  end
end

def product(out: Float32[], xs: Float32[], ys: Float32[], rows: Int, columns: Int, deep: Int)
  gpu for i in 0...rows
    for j in 0...columns
      let sum: Float32 = 0
      for k in 0...deep
        sum += xs[i * deep + k] * ys[k * columns + j]
      end
      out[i * columns + j] = sum
    end
  end
end

def heads(out: Float32[], xs: Float32[], tables: Int, rows: Int, columns: Int)
  gpu for h in 0...tables
    for i in 0...rows
      for j in 0...columns
        let sum: Float32 = 0
        for k in 0...4
          sum += xs[(i + h) * 4 + k] * xs[j * 4 + k]
        end
        out[(h * rows + i) * columns + j] = sum
      end
    end
  end
end

def total(xs: Float32[], n: Int) -> Float32
  let sum: Float32 = 0
  for i in 0...n
    sum += xs[i]
  end
  sum
end

n = 4096
let halves: Float16[] = Array.new(n, 0)
let shorts: Int16[] = Array.new(n, 0)
let singles: Float32[] = Array.new(n, 0)
for i in 0...n
  halves[i] = ((i * 7 % 41 - 20).to_f32 * 0.25).to_f16
  shorts[i] = (i * 11 % 301 - 150).to_i16
  singles[i] = (i * 5 % 13 - 6).to_f32
end
let out: Float32[] = Array.new(n, 0)

# From an even place or not, with a length that is no multiple of anything.
for wide in [1, 2, 7, 16, 33, 60]
  for start in 0...3
    sums(out, halves, shorts, 8, wide, start)
    print(wide, start, out.slice(0, 8)) if wide == 7
  end
  sums(out, halves, shorts, 60, wide, 1)
  print(wide, total(out, 60))
end

let near: Int8[] = Array.new(n, 3)
let other: Int8[] = Array.new(n, 3)
let low: Byte[] = Array.new(n, 9)
small(near, low, halves, 100)
print(near.slice(0, 40), low.slice(16, 48))
in_order(near, other, 100)
print(near.slice(32, 44), other.slice(32, 44))

# The same loop with few turns, then with many, and back.
for size in [1, 3, 8, 60, 9, 200, 2, 60]
  product(out, singles, singles, size, 20, 6)
  print(size, total(out, size * 20))
end
for size in [1, 5, 40, 3, 100]
  heads(out, singles, 4, size, 7)
  heads(out, singles, 2, 6, size)
  print(size, total(out, size * 12))
end

# Each branch asks for its own arrays, and loops that need nothing from each
# other may run at the same time.
let one: Float32[] = Array.new(n, 1)
let two: Float32[] = Array.new(n, 2)
for turn in 0...6
  if turn % 3 == 0
    product(one, singles, singles, 20, 20, 6)
  elsif turn % 3 == 1
    one[0] += 1
    two[turn] = one[0]
  else
    product(two, one, singles, 20, 20, 6)
  end
  gpu for i in 0...n
    out[i] = singles[i] + turn
  end
  gpu for i in 0...n
    near[i] = (i % 50 + turn).to_i8
  end
end
print(total(one, n), total(two, n), total(out, n), near.slice(0, 5))
