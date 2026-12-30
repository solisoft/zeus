const LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

def base64(n: Int) -> Int
  s = Array.new(n, 0.to_byte)
  for i in 0...n
    s[i] = (i * 7 + (i >> 8)).to_byte
  end
  let o: Byte[] = []
  i = 0
  while i + 3 <= n
    v = s[i] << 16 | s[i + 1] << 8 | s[i + 2]
    o.push(LETTERS.byte(v >> 18).to_byte)
    o.push(LETTERS.byte(v >> 12 & 63).to_byte)
    o.push(LETTERS.byte(v >> 6 & 63).to_byte)
    o.push(LETTERS.byte(v & 63).to_byte)
    i += 3
  end
  r = 0
  for i in 0...o.length
    r += o[i] * (i & 7)
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = base64(9000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
