def lu(n: Int) -> Int
  a = Array.new(n * n, 0.0)
  for i in 0...n
    for j in 0...n
      a[i * n + j] = if i == j
        n.to_f
      else
        ((i * j) % 13).to_f / 13.0
      end
    end
  end
  for k in 0...n
    for i in k + 1...n
      f = a[i * n + k] / a[k * n + k]
      a[i * n + k] = f
      for j in k + 1...n
        a[i * n + j] -= f * a[k * n + j]
      end
    end
  end
  s = 0.0
  for i in 0...n * n
    s += a[i]
  end
  (s * 1000.0).to_i
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = lu(400)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
