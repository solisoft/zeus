def floyd(n: Int) -> Int
  d = Array.new(n * n, 0)
  x = 42
  for i in 0...n * n
    x = (x * 1103515245 + 12345) % 2147483648
    d[i] = 1 + (x >> 16) % 1000
  end
  for k in 0...n
    for i in 0...n
      a = d[i * n + k]
      for j in 0...n
        t = a + d[k * n + j]
        d[i * n + j] = t if t < d[i * n + j]
      end
    end
  end
  r = 0
  for i in 0...n * n
    r += d[i]
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = floyd(300)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
