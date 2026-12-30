def parseint(n: Int) -> Int
  let s: Byte[] = []
  let t: Byte[] = Array.new(12, 0.to_byte)
  x = 42
  for i in 0...n
    x = (x * 1103515245 + 12345) % 2147483648
    v = x
    k = 0
    while true
      t[k] = (48 + v % 10).to_byte
      k += 1
      v /= 10
      break if v == 0
    end
    while k > 0
      k -= 1
      s.push(t[k])
    end
    s.push(10.to_byte)
  end
  text = s.to_s
  r = 0
  v = 0
  for i in 0...text.bytesize
    c = text.byte(i)
    if c == 10
      r = r ^ v
      v = 0
    else
      v = v * 10 + c - 48
    end
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = parseint(1000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
