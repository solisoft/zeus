def hashint(n: Int) -> Int
  let t: Hash<Int, Int> = {}
  x = 42
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    k = x >> 9
    t[k] = t.get(k, 0) + (i & 3)
  end
  r = t.length
  t.each do |k, v|
    r += v * (k & 15)
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = hashint(2000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
