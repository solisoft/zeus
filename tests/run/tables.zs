# Three loops, one in the other: tables, their rows and their columns. The card
# runs them together, and each table can be some columns of a larger one.
def products(out: Float32[], a: Float32[], b: Float32[], tables: Int, n: Int, m: Int, deep: Int)
  gpu for g in 0...tables
    for i in 0...n
      for j in 0...m
        let sum: Float32 = 0
        for k in 0...deep
          sum += a[(g * n + i) * deep + k] * b[(g * m + j) * deep + k]
        end
        out[(g * n + i) * m + j] = sum
      end
    end
  end
end

# What each head takes goes next to what the others took.
def side_by_side(out: Float32[], a: Float32[], b: Float32[], head: Int, shared: Int, groups: Int, n: Int, m: Int, deep: Int)
  gpu for g in 0...groups
    base = g * 100 + head
    for i in 0...n
      for j in 0...m
        let sum: Float32 = 0
        for k in 0...deep
          sum += a[(g * n + i) * deep + k] * b[(j * groups + g) * deep + k]
        end
        sum = -1 if j > i + head
        out[((i * groups + g) * shared + head) * m + j] = sum + base.to_f32
      end
    end
  end
end

def filled(size: Int, by: Int) -> Float32[]
  let xs: Float32[] = Array.new(size, 0)
  for i in 0...size
    xs[i] = (i * by % 17 - 8).to_f32
  end
  xs
end

def told(xs: Float32[]) -> Float
  sum = 0.0
  for i in 0...xs.length
    sum += xs[i].to_f * (i % 13 + 1)
  end
  sum
end

for size in [[1, 1, 1, 1], [3, 33, 31, 5], [2, 32, 64, 0], [5, 7, 40, 8], [4, 0, 9, 2], [70, 5, 3, 2]]
  tables = size[0]
  n = size[1]
  m = size[2]
  deep = size[3]
  a = filled(tables * n * deep + 1, 5)
  b = filled(tables * m * deep + 1, 7)
  let out: Float32[] = Array.new(tables * n * m + 2, 9)
  products(out, a, b, tables, n, m, deep)
  print(out[0], out[out.length - 1], told(out))
  let wide: Float32[] = Array.new(tables * 2 * n * m + 1, 9)
  for head in 0...2
    side_by_side(wide, a, b, head, 2, tables, n, m, deep)
  end
  print(wide[0], wide[wide.length - 1], told(wide))
end

# The cores have the same places.
let places: Int[] = Array.new(2 * 3 * 4, 0)
parallel for i in 0...3
  for row in 0...2
    for k in 0...4
      places[(row * 3 + i) * 4 + k] = i * 10 + k
    end
  end
end
print(places)
