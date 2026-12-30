def life(n: Int, g: Int) -> Int
  a = Array.new(n * n, 0.to_byte)
  b = Array.new(n * n, 0.to_byte)
  x = 42
  for i in 0...n * n
    x = (x * 1103515245 + 12345) % 2147483648
    a[i] = ((x >> 16) & 1).to_byte
  end
  for k in 0...g
    for y in 1...n - 1
      for x in 1...n - 1
        at = y * n + x
        c = a[at - n - 1] + a[at - n] + a[at - n + 1] + a[at - 1] + a[at + 1] + a[at + n - 1] + a[at + n] + a[at + n + 1]
        b[at] = if c == 3 or (c == 2 and a[at] == 1)
          1.to_byte
        else
          0.to_byte
        end
      end
    end
    t = a
    a = b
    b = t
  end
  r = 0
  for i in 0...n * n
    r += a[i]
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = life(1000, 20)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
