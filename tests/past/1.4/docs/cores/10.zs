# The square of the distance between two points.
def distance(xs: Float32[], ys: Float32[]) -> Float
  assert(xs.length == ys.length)
  sums = Float32x8.new(0)
  i = 0
  while i + 8 <= xs.length
    gap = xs.load(i) - ys.load(i)
    sums += gap * gap
    i += 8
  end
  # Those that do not fill a vector.
  total = sums.sum
  while i < xs.length
    gap = xs[i] - ys[i]
    total += gap * gap
    i += 1
  end
  total
end

let xs: Float32[] = [1, 2, 3, 4, 5, 6, 7, 8, 9]
let ys: Float32[] = [2, 2, 2, 2, 2, 2, 2, 2, 2]
print(distance(xs, ys))
