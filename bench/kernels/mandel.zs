def mandel(w: Int, h: Int) -> Int
  r = 0
  for y in 0...h
    for x in 0...w
      a = x.to_f * 3.0 / w - 2.0
      b = y.to_f * 2.0 / h - 1.0
      u = 0.0
      v = 0.0
      i = 0
      while i < 100 and u * u + v * v <= 4.0
        t = u * u - v * v + a
        v = 2.0 * u * v + b
        u = t
        i += 1
      end
      r += i
    end
  end
  r
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = mandel(1000, 600)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
