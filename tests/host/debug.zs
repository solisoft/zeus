# Read by gdb in tests/suite.rs, which knows the line numbers.
struct Point
  on: Bool
  small: Float32
  x: Float
  name: String
end

def total(xs: Int[], limit: Int) -> Int
  # A breakpoint on the function stops on the next line.
  sum = 0
  for i in 0...xs.length
    part = xs[i] * 2
    if part > limit
      extra = part - limit
      sum += extra
    end
  end
  sum
end

def pick(points: Point[], names: Hash<String, Int>, i: Int) -> Float
  p = points[0]
  p = points[i]
  p.x * names[p.name]
end

def apply(f: Fn(Int) -> Int) -> Int
  f(4)
end

names = {"ada": 4}
points = [Point.new(on: true, small: 2.5, x: 1.5, name: "ada")]
xs = [3, 4, 5]
print(total(xs, 7))
print(pick(points, names, 0))
base = 5
print(apply() do |n|
  part = n * 2
  part + base
end)
print(pick(points, names, 1))
