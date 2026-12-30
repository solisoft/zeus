# What the graphics card does not have.
struct Named
  name: String
  x: Float32
end

struct Pair
  a: Float32
  b: Float32
end

def fib(n: Int) -> Int
  return n if n < 2

  fib(n - 1) + fib(n - 2)
end

def half(x: Float) -> Float
  x / 2
end

def inner(xs: Int[]) -> Int
  sum = 0
  gpu for i in 0...xs.length
    sum += xs[i]
  end
  sum
end

n = 4
wide = Array.new(n, 0.5)
let xs: Float32[] = Array.new(n, 1)
ints = Array.new(n, 0)
others = Array.new(n, 0)
words = Array.new(n, "")
pairs = Array.new(n, Pair.new(a: 1, b: 2))
rows = [[1, 2], [3, 4], [5, 6], [7, 8]]
pair = Named.new(name: "a", x: 1)
gpu for i in 0...n
  wide[i] = 1.0  #! E0217
end
gpu for i in 0...n
  xs[i] = (i * 0.5).to_f32  #! E0217
end
gpu for i in 0...n
  xs[i] = half(2).to_f32  #! E0217
end
gpu for i in 0...n
  words[i] = "a"  #! E0217
end
gpu for i in 0...n
  ints[i] = "#{i}".length  #! E0217
end
gpu for i in 0...n
  ints[i] = fib(i)  #! E0217
end
gpu for i in 0...n
  ints[i] = [i, 2, 3].sum  #! E0217
end
gpu for i in 0...n
  xs[i] = pairs[i].a  #! E0217
end
gpu for i in 0...n
  ints[i] = rows[i][0]  #! E0217
end
gpu for i in 0...n
  xs[i] = pair.name.length.to_f32  #! E0217
end
gpu for i in 0...n
  ints[i] = i + 3_000_000_000  #! E0217
end
gpu for i in 0...n
  ints[i] = inner(others)  #! E0217
end
gpu for i in 0...n
  try  #! E0217
    ints[i] = 1
  catch
    ints[i] = 2
  end
end
