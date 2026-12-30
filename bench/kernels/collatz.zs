def collatz(n: Int) -> Int
  best = 0
  at = 0
  for i in 1...n
    x = i
    c = 0
    while x != 1
      x = if x % 2 == 0
        x / 2
      else
        3 * x + 1
      end
      c += 1
    end
    if c > best
      best = c
      at = i
    end
  end
  at * 1000 + best
end

best = 1e9
r = 0
for k in 0...7
  t = clock()
  arena
    r = collatz(500000)
  end
  t = clock() - t
  best = t if t < best
end
print(r)
print(best * 1000.0)
