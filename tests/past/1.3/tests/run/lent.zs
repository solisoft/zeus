# Blocks with loops for the card, given to functions that touch arrays or not.
def double(xs: Float32[])
  gpu for i in 0...xs.length
    xs[i] = xs[i] * 2 + 1
  end
end

def times(n: Int, work: Fn(Int) -> Void)
  for i in 0...n
    work(i)
  end
end

def around(n: Int, work: Fn(Int) -> Void)
  times(n) { |i| work(i + 1) }
end

def spied(xs: Float32[], work: Fn(Int) -> Void) -> Float32
  let sum: Float32 = 0
  for i in 0...3
    sum += xs[i]
    work(i)
    sum += xs[i]
    xs[0] = 5
  end
  sum
end

def passed(xs: Float32[], work: Fn(Int) -> Void) -> Float32
  first = xs[1]
  times(2, work)
  first + xs[1]
end

def answer(work: Fn() -> Float32) -> Float32
  work() + work()
end

let xs: Float32[] = [1, 2, 3, 4]
times(3) { |_i| double(xs) }
print(xs)
around(2) do |i|
  double(xs)
  double(xs) if i == 2
end
print(xs[3])
print(spied(xs) { |_i| double(xs) }, xs)
print(passed(xs) { |_i| double(xs) }, xs)
x = answer() do
  double(xs)
  xs[2]
end
print(x, xs[2])
y = xs[0] + answer() do
  double(xs)
  xs[0]
end
print(y, xs[0])
let made: Float32[] = [0]
times(2) do |i|
  made = [i.to_f32, 7]
  double(made)
  let other: Float32[] = [made[0], made[1], xs[1]]
  double(other)
  xs[1] = other[2]
end
print(made, xs)
total = [1, 2].map do |k|
  double(xs)
  xs[k]
end
print(total, xs)
