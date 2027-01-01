# Contextual `pure` modifier enforces no external side effects.
pure def double(x: Int) -> Int
  x * 2
end

pure def doubled_all(xs: Int[]) -> Int[]
  let out: Int[] = []
  for x in xs
    out.push(double(x))
  end
  out
end

struct Counter
  value: Int

  pure def plus(n: Int) -> Int
    @value + n
  end
end

# `pure` stays usable as an ordinary identifier.
pure = 7
c = Counter.new(value: pure)
print(c.plus(3))
print(doubled_all([1, 2, 3]))
