def a(i: Int, j: Int) -> Float
  1.0 / ((i + j) * (i + j + 1) / 2 + i + 1)
end

def mul_av(n: Int, v: Float[], out: Float[])
  for i in 0...n
    s = 0.0
    for j in 0...n
      s += a(i, j) * v[j]
    end
    out[i] = s
  end
end

def mul_atv(n: Int, v: Float[], out: Float[])
  for i in 0...n
    s = 0.0
    for j in 0...n
      s += a(j, i) * v[j]
    end
    out[i] = s
  end
end

def spectral(n: Int) -> Int
  u = Array.new(n, 1.0)
  v = Array.new(n, 0.0)
  t = Array.new(n, 0.0)
  for i in 0...5
    mul_av(n, u, t)
    mul_atv(n, t, v)
    mul_av(n, v, t)
    mul_atv(n, t, u)
  end
  x = 0.0
  y = 0.0
  for i in 0...n
    x += u[i] * v[i]
    y += v[i] * v[i]
  end
  ((x / y).sqrt * 1e9).to_i
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = spectral(700)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
