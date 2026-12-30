def rot(x: Int, n: Int) -> Int
  (x >> n | x << (32 - n)) & 0xffffffff
end

def constants -> Int[]
  [0x428a2f98,0x71374491,0xb5c0fbcf,0xe9b5dba5,0x3956c25b,0x59f111f1,0x923f82a4,0xab1c5ed5,0xd807aa98,0x12835b01,0x243185be,0x550c7dc3,0x72be5d74,0x80deb1fe,0x9bdc06a7,0xc19bf174,0xe49b69c1,0xefbe4786,0x0fc19dc6,0x240ca1cc,0x2de92c6f,0x4a7484aa,0x5cb0a9dc,0x76f988da,0x983e5152,0xa831c66d,0xb00327c8,0xbf597fc7,0xc6e00bf3,0xd5a79147,0x06ca6351,0x14292967,0x27b70a85,0x2e1b2138,0x4d2c6dfc,0x53380d13,0x650a7354,0x766a0abb,0x81c2c92e,0x92722c85,0xa2bfe8a1,0xa81a664b,0xc24b8b70,0xc76c51a3,0xd192e819,0xd6990624,0xf40e3585,0x106aa070,0x19a4c116,0x1e376c08,0x2748774c,0x34b0bcb5,0x391c0cb3,0x4ed8aa4a,0x5b9cca4f,0x682e6ff3,0x748f82ee,0x78a5636f,0x84c87814,0x8cc70208,0x90befffa,0xa4506ceb,0xbef9a3f7,0xc67178f2]
end

def block(h: Int[], s: Byte[], at: Int, w: Int[], kk: Int[])
  for i in 0...16
    w[i] = s[at + 4 * i] << 24 | s[at + 4 * i + 1] << 16 | s[at + 4 * i + 2] << 8 | s[at + 4 * i + 3]
  end
  for i in 16...64
    x = w[i - 15]
    y = w[i - 2]
    w[i] = (w[i - 16] + (rot(x, 7) ^ rot(x, 18) ^ x >> 3) + w[i - 7] + (rot(y, 17) ^ rot(y, 19) ^ y >> 10)) & 0xffffffff
  end
  a = h[0]
  b = h[1]
  c = h[2]
  d = h[3]
  e = h[4]
  f = h[5]
  g = h[6]
  k = h[7]
  for i in 0...64
    t = k + (rot(e, 6) ^ rot(e, 11) ^ rot(e, 25)) + ((e & f) ^ ((e ^ -1) & g)) + kk[i] + w[i]
    u = (rot(a, 2) ^ rot(a, 13) ^ rot(a, 22)) + ((a & b) ^ (a & c) ^ (b & c))
    k = g
    g = f
    f = e
    e = (d + t) & 0xffffffff
    d = c
    c = b
    b = a
    a = (t + u) & 0xffffffff
  end
  h[0] = (h[0] + a) & 0xffffffff
  h[1] = (h[1] + b) & 0xffffffff
  h[2] = (h[2] + c) & 0xffffffff
  h[3] = (h[3] + d) & 0xffffffff
  h[4] = (h[4] + e) & 0xffffffff
  h[5] = (h[5] + f) & 0xffffffff
  h[6] = (h[6] + g) & 0xffffffff
  h[7] = (h[7] + k) & 0xffffffff
end

def sha256(n: Int) -> Int
  s = Array.new(n, 0.to_byte)
  for i in 0...n
    s[i] = (i * 7 + (i >> 8)).to_byte
  end
  h = [0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c, 0x1f83d9ab, 0x5be0cd19]
  w = Array.new(64, 0)
  kk = constants()
  i = 0
  while i + 64 <= n
    block(h, s, i, w, kk)
    i += 64
  end
  h[0] ^ h[7]
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = sha256(6000000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
