def hashstr(n: Int) -> Int
  let parts: Byte[] = []
  x = 42
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    parts.push(119.to_byte)
    v = (x >> 16) % 5000
    parts.push((48 + v / 1000).to_byte) if v >= 1000
    parts.push((48 + v / 100 % 10).to_byte) if v >= 100
    parts.push((48 + v / 10 % 10).to_byte) if v >= 10
    parts.push((48 + v % 10).to_byte)
    parts.push(32.to_byte)
  end
  s = parts.to_s
  let t: Hash<String, Int> = {}
  start = 0
  for i in 0...s.bytesize
    if s.byte(i) == 32
      w = s.byteslice(start, i - start)
      t[w] = t.get(w, 0) + 1
      start = i + 1
    end
  end
  r = 0
  t.each do |w, c|
    r += c * w.bytesize
  end
  r * 10000 + t.length
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = hashstr(1000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
