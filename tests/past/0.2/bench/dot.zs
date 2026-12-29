# The worst case for overflow checks: a loop C turns into vector instructions.
def dot(a: Int[], b: Int[]) -> Int
  total = 0
  for i in 0...a.length
    total += a[i] * b[i]
  end
  total
end

n = 4096
a = Array.new(n, 0)
b = Array.new(n, 0)
for i in 0...n
  a[i] = i % 7
  b[i] = i % 11
end
sum = 0
for r in 0...100000
  a[r % n] = r % 5
  sum += dot(a, b)
end
print(sum)
