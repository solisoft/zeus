def edit(n: Int) -> Int
  a = Array.new(n, 0.to_byte)
  b = Array.new(n, 0.to_byte)
  x = 42
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    a[i] = (97 + x / 65536 % 4).to_byte
    x = (x * 1103515245 + 12345) % 2147483648
    b[i] = (97 + x / 65536 % 4).to_byte
  end
  row = Array.new(n + 1, 0)
  for j in 0..n
    row[j] = j
  end
  for i in 1..n
    diag = row[0]
    row[0] = i
    for j in 1..n
      up = row[j]
      best = diag
      best += 1 if a[i - 1] != b[j - 1]
      best = up + 1 if up + 1 < best
      best = row[j - 1] + 1 if row[j - 1] + 1 < best
      row[j] = best
      diag = up
    end
  end
  row[n]
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = edit(3000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
