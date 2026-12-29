# fails: index 700 is out of bounds (length 700) at 14:24
# The error is always the one of the first turn that fails, as on one core.
def slow(i: Int) -> Int
  k = i
  for j in 0...500
    k = (k * 31 + j) % 1000003
  end
  k
end

xs = Array.new(700, 0)
ys = Array.new(5000, 0)
parallel for i in 0...5000
  ys[i] = slow(i) + xs[i] / (i - 4000)
end
print(ys[0])
