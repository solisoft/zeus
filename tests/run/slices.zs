# A slice that `sum`, `dot`, `min` or `max` reads at once is not copied, and
# gives what a copy would.
def grow(xs: Int[]) -> Int[]
  xs[0] = 100
  [1, 1]
end

struct P
  xs: Float32[]
end

export def part(xs: Float[], ys: Float[], from: Int, to: Int) -> Float
  xs.slice(from, to).dot(ys.slice(from, to))
end

xs = [5, 3, 9, 1, 7]
print(xs.slice(1, 3).sum, xs.slice(-2).sum, xs.slice(1).min ?? 0, xs.slice(0, 3).max ?? 0, xs.slice(9).max ?? -1, xs.slice(3, 1).sum)
print(xs.slice(-100, 100).sum, xs.slice(2, -1).sum, xs.slice(0, 2).dot(grow(xs)), xs[0])
print(xs.slice(1, 3).dot(xs.slice(2, 4)), xs.slice(xs.slice(3).min ?? 0).sum)
let small: Int8[] = [1, -2, 3]
let half: Float16[] = [0.5, 1.5, -4.0]
let p = P.new(xs: [1.5, 2.5, -0.0, 0.0])
print(small.slice(1).sum, small.slice(1).min ?? 9, half.slice(0, 2).max ?? 0.0, half.slice(1).dot(half.slice(0, 2)))
print(p.xs.slice(2).min ?? 1.0, p.xs.slice(0, -1).min ?? 1.0, p.xs.slice(2).max ?? 1.0, p.xs.slice(3).max ?? 1.0)
print(["b", "a", "c"].slice(0, 2).min ?? "", [[1, 2], [3]].map { |x| x.slice(0, 1).sum })
none = 0.0 / 0.0
a = [none, 1.0, 2.0]
b = [1.0, none, 0.5]
print(a.min ?? 0.0, b.min ?? 0.0, b.max ?? 0.0, part([1.0, 2.0, 3.0], [1.0, 1.0, 2.0], 1, 3))
ys = Array.new(100, 1.5)
ys[40] = none
ys[41] = -3.0
ys[77] = 8.0
zs = ys.map { |y| y.abs * 0.0 }
zs[50] = -0.0
zs[40] = 0.0
print(ys.min ?? 0.0, ys.max ?? 0.0, zs.min ?? 1.0, zs.slice(50).min ?? 1.0, zs.max ?? 1.0)
