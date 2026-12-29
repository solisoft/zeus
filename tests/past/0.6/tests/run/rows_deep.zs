# Rows that have rows, and rows cut in vectors.
struct Box
  rows: Int
  cols: Int
end

def cube(n: Int, m: Int, k: Int) -> Int[]
  out = Array.new(n * m * k, 0)
  parallel for i in 0...n
    for j in 0...m
      row = (i * m + j) * k
      for l in 0...k
        out[row + l] = i * 100 + j * 10 + l
      end
    end
  end
  out
end

def flat(b: Box, n: Int) -> Int[]
  out = Array.new(n * b.rows * b.cols, 0)
  parallel for i in 0...n
    for x in 0...b.rows * b.cols
      out[i * (b.cols * b.rows) + x] += i
    end
    for r in 0...b.rows
      for c in 0...b.cols
        out[i * b.rows * b.cols + r * b.cols + c] += 10
      end
    end
  end
  out
end

def blocks(n: Int) -> Float[]
  xs = Array.new(n * 4 * 16, 0.0)
  parallel for i in 0...n
    for r in 0...4
      for b in 0...2
        xs.store(i * 64 + r * 16 + b * 8 + 4, Floatx4.new(i * 100 + r * 10 + b))
      end
    end
  end
  xs
end

print(cube(2, 3, 4))
print(flat(Box.new(rows: 2, cols: 3), 2))
print(blocks(2))
