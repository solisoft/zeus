def crc(n: Int) -> Int
  s = Array.new(n, 0.to_byte)
  for i in 0...n
    s[i] = (i * 7 + (i >> 8)).to_byte
  end
  t = Array.new(256, 0)
  for i in 0...256
    c = i
    for k in 0...8
      c = if c & 1 == 1
        0xedb88320 ^ (c >> 1)
      else
        c >> 1
      end
    end
    t[i] = c
  end
  c = 0xffffffff
  for i in 0...n
    c = t[(c ^ s[i]) & 255] ^ (c >> 8)
  end
  c ^ 0xffffffff
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = crc(20000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
