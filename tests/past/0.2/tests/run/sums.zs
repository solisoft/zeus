# `sum` and `dot`, below and above the size of a block, and with a rest.
def by_hand(a: Float[], b: Float[]) -> Float
  total = 0.0
  for i in 0...a.length
    total += a[i] * b[i]
  end
  total
end

let none: Float[] = []
print(none.sum, none.dot(none), [0.5].sum, [3, 4].dot([5, 6]), "abc".bytes.sum)

for n in [1, 15, 16, 17, 31, 32, 33, 1023, 1024, 1025, 5000]
  a = Array.new(n, 0.0)
  b = Array.new(n, 2.0)
  let fa: Float32[] = Array.new(n, 0)
  let fb: Float32[] = Array.new(n, 0.5)
  ints = Array.new(n, 0)
  for i in 0...n
    a[i] = i.to_f
    fa[i] = i
    ints[i] = i
  end
  want = n * (n - 1) / 2
  assert(a.sum == want.to_f)
  assert(a.dot(b) == by_hand(a, b))
  assert(fa.sum == want.to_f)
  assert(fa.dot(fb) == want / 2.0)
  assert(ints.sum == want)
  assert(ints.dot(ints) == (n - 1) * n * (2 * n - 1) / 6)
end

# One order of additions, so one answer everywhere.
tenths = Array.new(1000, 0.1)
let singles: Float32[] = Array.new(1000, 0.1)
print(tenths.sum, singles.sum, tenths.dot(tenths), singles.dot(singles))
