def knapsack(items: Int, cap: Int) -> Int
  b = Array.new(cap + 1, 0)
  x = 42
  for i in 0...items
    x = (x * 1103515245 + 12345) % 2147483648
    w = 1 + (x >> 16) % 100
    x = (x * 1103515245 + 12345) % 2147483648
    v = (x >> 16) % 1000
    c = cap
    while c >= w
      t = b[c - w] + v
      b[c] = t if t > b[c]
      c -= 1
    end
  end
  b[cap]
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = knapsack(1000, 20000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
