def histogram(n: Int) -> Int
  s = Array.new(n, 0.to_byte)
  x = 42
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    s[i] = (x >> 16).to_byte
  end
  c = Array.new(256, 0)
  for k in 0...8
    for i in 0...n
      c[s[i]] += 1
    end
  end
  r = 0
  for i in 0...256
    r += c[i] * i
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = histogram(4000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
