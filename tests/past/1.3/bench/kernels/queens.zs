def q(all: Int, c: Int, l: Int, r: Int) -> Int
  return 1 if c == all

  n = 0
  f = all & ((c | l | r) ^ -1)
  while f != 0
    b = f & -f
    f = f ^ b
    n += q(all, c | b, (l | b) << 1, (r | b) >> 1)
  end
  n
end

def queens(n: Int) -> Int
  q((1 << n) - 1, 0, 0, 0)
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = queens(11)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
