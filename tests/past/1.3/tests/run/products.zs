# Products of matrices large enough for the instructions that some cards have for
# them, 16 rows by 16 columns at once: numbers of 16 bits, and numbers of 8 bits
# in blocks that have a scale.
def halves(out: Float16[], a: Float16[], b: Float16[], tables: Int, rows: Int, columns: Int, deep: Int)
  gpu for g in 0...tables
    for i in 0...rows
      for j in 0...columns
        let sum: Float32 = 0
        for k in 0...deep
          sum += a[(i * tables + g) * deep + k] * b[(g * deep + k) * columns + j]
        end
        out[(g * rows + i) * columns + j] = (sum * 0.5).to_f16
      end
    end
  end
end

# What a table has after some place, and a line that changes the sign of some sums.
def after(out: Float32[], a: Float16[], b: Float16[], rows: Int, columns: Int, deep: Int, from: Int)
  gpu for i in 0...rows
    for j in 0...columns
      let sum: Float32 = 0
      for k in from...deep
        x = a[k * rows + i]
        sum += x * b[j * deep + k]
      end
      sum = -sum if j > i
      out[j * rows + i] += sum
    end
  end
end

def blocks(out: Float32[], a: Int8[], scales: Float16[], b: Int8[], steps: Float32[], rows: Int, columns: Int, blocks: Int)
  gpu for i in 0...rows
    for j in 0...columns
      let sum: Float32 = 0
      for n in 0...blocks
        x = (i * blocks + n) * 32
        y = (j * blocks + n) * 32
        part = 0
        for k in 0...32
          part += a[x + k] * b[y + k]
        end
        sum += part.to_f32 * scales[i * blocks + n] * steps[j * blocks + n]
      end
      out[j * rows + i] += sum
    end
  end
end

def small(count: Int, by: Int) -> Float16[]
  let xs: Float16[] = Array.new(count, 0.0.to_f32.to_f16)
  for i in 0...count
    xs[i] = (i * by % 15 - 7).to_f16
  end
  xs
end

def bytes(count: Int, by: Int) -> Int8[]
  let xs: Int8[] = Array.new(count, 0)
  for i in 0...count
    xs[i] = (i * by % 255 - 127).to_i8
  end
  xs
end

# The sums of 16 bits may differ in their last digits on such a card.
def told(xs: Float32[]) -> Int
  sum = 0
  for i in 0...xs.length
    sum += (xs[i] * 16).round * (i % 13 + 1)
  end
  sum
end

for size in [[1, 128, 160, 40], [3, 100, 170, 33], [2, 16, 1024, 16], [1, 15, 1200, 20], [4, 129, 127, 1]]
  tables = size[0]
  rows = size[1]
  columns = size[2]
  deep = size[3]
  a = small(tables * rows * deep, 7)
  b = small(tables * columns * deep, 11)
  let near: Float16[] = Array.new(tables * rows * columns, 0.0.to_f32.to_f16)
  halves(near, a, b, tables, rows, columns, deep)
  let out: Float32[] = Array.new(rows * columns, 1)
  for from in 0...3
    after(out, a, b, rows, columns, deep, from * 8)
  end
  print(size, told(near.map { |x| x.to_f32 }), told(out), out[1], out[out.length - 1].round)
end

for size in [[128, 128, 1], [256, 65, 9], [1000, 17, 4], [31, 600, 6], [16, 1024, 3]]
  rows = size[0]
  columns = size[1]
  many = size[2]
  scales = small(rows * many, 3).map { |x| (x * 0.25).to_f16 }
  let steps: Float32[] = Array.new(columns * many, 0.5)
  steps[1] = 2
  let out: Float32[] = Array.new(rows * columns, 1)
  for turn in 0...2
    blocks(out, bytes(rows * many * 32, 37), scales, bytes(columns * many * 32, 91), steps, rows, columns, many)
  end
  print(size, told(out), out[1], out[out.length - 1])
end
