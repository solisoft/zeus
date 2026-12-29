struct Inner
  k: Int
end

struct P
  n: Int
  xs: Int[]
  inner: Inner

  def up
    @n += 1
    @inner.k += 1
  end

  def far -> Int
    @n + 100
  end

  def take(other: P)
    other.n = 0  #! E0207
    @n = other.n
  end
end

def f(p: P, n: Int) -> Int
  p.n += 1  #! E0207
  p.inner.k = 2  #! E0207
  p.up  #! E0207
  p.xs[0] = 5
  p.xs.push(n)
  n += 1
  mine = p
  mine.n += 1
  mine.up
  mine.far + p.far + n
end

def g(p: P?)
  if p != nil
    p.n = 3  #! E0207
  end
end

def each(ps: P[], h: Fn(P) -> Void)
  for p in ps
    h(p)
  end
end

ps = [P.new(n: 1, xs: [1], inner: Inner.new(k: 1))]
each(ps) { |p| p.n += 1 }  #! E0207
p = ps[0]
p = p.with(n: 3)
p.n += f(p, 1)
