struct P
  x: Float
  y: Float
end

def sort(xs: Int[]) -> Int
  moves = 0
  for i in 1...xs.length
    j = i
    while j > 0 && xs[j - 1] > xs[j]
      t = xs[j]
      xs[j] = xs[j - 1]
      xs[j - 1] = t
      j -= 1
      moves += 1
    end
  end
  moves
end

def primes(n: Int) -> Int[]
  let flags: Bool[] = []
  for i in 0..n
    flags.push(true)
  end
  let out: Int[] = []
  for i in 2..n
    next unless flags[i]
    out.push(i)
    j = i * i
    while j <= n
      flags[j] = false
      j += i
    end
  end
  out
end

xs = [5, 3, 9, 1, 7, 2]
print(sort(xs))
for x in xs
  print(x)
end
print(xs[-1], xs.pop, xs.length, len(xs))
ps = primes(50)
print(ps.length, ps[0], ps[-1])
p = P.new(1.5, 2.0)
q = p.with(x: 9.0)
print(p.x, q.x, q.y)
ys = xs
ys[0] = 100
print(xs[0])
for i in 3..1
  print("never")
end
