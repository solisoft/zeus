# A GPU-resident array stored inside another array and modified through it must
# be sent back to the card before the next `gpu for`.
struct Box
  xs: Float32[]
end

def make(n: Int) -> Float32[]
  let xs: Float32[] = Array.new(n, 0.0)
  gpu for i in 0...n
    xs[i] = 1.0
  end
  xs
end

def through(xs: Float32[]) -> Float32
  rows = [xs]
  rows[0][0] = 100.0
  rows[0][0]
end

def twice(xs: Float32[], n: Int)
  gpu for i in 0...n
    xs[i] = xs[i] * 2.0
  end
end

b = Box.new(xs: make(5000))
print(through(b.xs))
twice(b.xs, 5000)
print(b.xs[0], b.xs[1])
