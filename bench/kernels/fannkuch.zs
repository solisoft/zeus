def fannkuch(n: Int) -> Int
  p = Array.new(n, 0)
  q = Array.new(n, 0)
  s = Array.new(n, 0)
  sign = 1
  maxflips = 0
  sum = 0
  for i in 0...n
    p[i] = i
    q[i] = i
    s[i] = i
  end
  while true
    q0 = p[0]
    if q0 != 0
      for i in 1...n
        q[i] = p[i]
      end
      flips = 1
      while true
        qq = q[q0]
        if qq == 0
          sum += sign * flips
          maxflips = flips if flips > maxflips
          break
        end
        q[q0] = q0
        if q0 >= 3
          i = 1
          j = q0 - 1
          while true
            swap(q, i, j)
            i += 1
            j -= 1
            break if i >= j
          end
        end
        q0 = qq
        flips += 1
      end
    end
    if sign == 1
      swap(p, 0, 1)
      sign = -1
    else
      swap(p, 1, 2)
      sign = 1
      for i in 2...n
        sx = s[i]
        if sx != 0
          s[i] = sx - 1
          break
        end
        return sum * 1000 + maxflips if i == n - 1

        s[i] = i
        t = p[0]
        for j in 0..i
          p[j] = p[j + 1]
        end
        p[i + 1] = t
      end
    end
  end
  0
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = fannkuch(9)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
