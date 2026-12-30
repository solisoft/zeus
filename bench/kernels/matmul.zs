def mul(a: Float[], b: Float[], c: Float[], n: Int)
  for i in 0...n
    for k in 0...n
      x = a[i * n + k]
      for j in 0...n
        c[i * n + j] += x * b[k * n + j]
      end
    end
  end
end

def matmul(n: Int) -> Int
  a = Array.new(n * n, 0.0)
  b = Array.new(n * n, 0.0)
  c = Array.new(n * n, 0.0)
  for i in 0...n * n
    a[i] = i % 7
    b[i] = i % 5
  end
  mul(a, b, c, n)
  s = 0.0
  for i in 0...n * n
    s += c[i]
  end
  s.to_i
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = matmul(400)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
