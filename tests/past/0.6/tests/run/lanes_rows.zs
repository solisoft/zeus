# Turns that store vectors in their own row.
def product(a: Float32[], b: Float32[], c: Float32[], n: Int)
  parallel for i in 0...n
    for k in 0...n
      x = Float32x8.new(a[i * n + k])
      for j in 0...n / 8
        at = i * n + j * 8
        c.store(at, c.load(at) + x * b.load(k * n + j * 8))
      end
      for j in n / 8 * 8...n
        c[i * n + j] += x[0] * b[k * n + j]
      end
    end
  end
end

n = 43
let a: Float32[] = Array.new(n * n, 0.0)
let b: Float32[] = Array.new(n * n, 0.0)
let c: Float32[] = Array.new(n * n, 0.0)
for i in 0...n * n
  a[i] = (i % 7).to_f32
  b[i] = (i % 5).to_f32
end
product(a, b, c, n)
print(c.sum)
xs = Array.new(64, 0.0)
parallel for i in 0...4
  xs.store(i * 16, Floatx4.new(i.to_f))
  xs.store(12 + i * 16, Floatx4.new(1))
  for k in 0...2
    xs.store(i * 16 + 4 * k, xs.load(i * 16 + k * 4) + 2)
  end
end
print(xs)
