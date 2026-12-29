# A turn of a parallel loop writes a row.
struct Sizes
  rows: Int
  cols: Int
end

def product(a: Float32[], b: Float32[], c: Float32[], n: Int)
  parallel for i in 0...n
    row = i * n
    for k in 0...n
      x = a[row + k]
      for j in 0...n
        c[row + j] += x * b[k * n + j]
      end
    end
  end
end

def turned(a: Float[], s: Sizes) -> Float[]
  out = Array.new(s.rows * s.cols, 0.0)
  parallel for c in 0...s.cols
    for r in 0...s.rows
      out[s.rows * c + r] = a[r * s.cols + c]
    end
  end
  out
end

n = 40
let a: Float32[] = Array.new(n * n, 0.0)
let b: Float32[] = Array.new(n * n, 0.0)
let c: Float32[] = Array.new(n * n, 0.0)
for i in 0...n * n
  a[i] = (i % 7).to_f32
  b[i] = (i % 5).to_f32
end
product(a, b, c, n)
print(c.sum, c.slice(0, 3), c.slice(-3))
print(turned([1.0, 2.0, 3.0, 4.0, 5.0, 6.0], Sizes.new(rows: 2, cols: 3)))
const W = 4
grid = Array.new(3 * W, 0)
total = 0
parallel for i in 0...3
  for j in 0...W
    grid[j + W * i] = i * 10 + j
    total += grid[i * 4 + j]
  end
end
print(grid, total)

# Below the diagonal, and a row that reads itself.
let low: Int[] = Array.new(16, 0)
parallel for i in 0...4
  for j in 1...4
    at = i * 4 + j
    low[at] = i - j if j < i
    low[at] += low[i * 4 + j] * 2
  end
end
print(low)
