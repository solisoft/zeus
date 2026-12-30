# Totals of small numbers, which a loop adds up without checking each addition.
def products(a: Int8[], b: Int8[], from: Int, count: Int, start: Int) -> Int
  total = start
  for i in 0...count
    total += a[from + i] * b[i]
  end
  total
end

def several(a: Byte[], b: Int16[], last: Int) -> Int
  sum = 0
  gap = 100
  square = 0
  for i in 0..last
    x = a[i] - 128
    sum += x
    gap -= (b[i] - x).abs
    square = x * x + square
  end
  print(sum, gap, square)
  sum + gap + square
end

# 32 bits are not enough for these.
def wide(a: Int32[], b: Int16[]) -> Int
  total = 0
  for i in 0...a.length
    total += a[i] * b[i]
  end
  total
end

# Each turn reads the total, or can stop, so all are checked.
def running(a: Int8[], out: Int[]) -> Int
  total = 0
  for i in 0...a.length
    total += a[i]
    out[i] = total
  end
  for i in 0...a.length
    total += a[i]
    break if a[i] == 9
  end
  total
end

let low: Int8[] = Array.new(300_000, -128)
print(products(low, low, 0, 300_000, 0), products(low, low, 7, 131_072, 5), products(low, low, 7, 131_071, -5))
print(products(low, low, 299_999, 1, 0), products(low, low, 0, 0, 3))
let up: Byte[] = Array.new(200_000, 255)
let down: Int16[] = Array.new(200_000, -32_768)
up[3] = 0
print(several(up, down, 199_999), several(up, down, 0))
let large: Int32[] = Array.new(70_000, -2_147_483_648)
print(wide(large, down))
let mixed: Int8[] = [1, -2, 9, 4]
out = Array.new(4, 0)
print(running(mixed, out), out)

# A row of a table with a scale for each part of it.
def scaled(small: Int8[], scales: Float32[], from: Int, x: Int8[]) -> Float32
  let sum: Float32 = 0
  for b in 0...scales.length
    at = from + b * 8
    part = 0
    for i in 0...8
      part += small[at + i] * x[b * 8 + i]
    end
    sum += part.to_f32 * scales[b]
  end
  sum
end

let table: Int8[] = []
for i in 0...64
  table.push((i * 5 % 256 - 128).to_i8)
end
print(scaled(table, [0.5, 0.25, 2], 40, table))
