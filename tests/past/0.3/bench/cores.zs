# The Mandelbrot set, 1200 by 800, with `for` and with `parallel for`.
def steps(cx: Float, cy: Float) -> Int
  x = 0.0
  y = 0.0
  for n in 0...300
    a = x * x
    b = y * y
    return n if a + b > 4.0

    y = 2.0 * x * y + cy
    x = a - b + cx
  end
  300
end

def at(i: Int, w: Int, h: Int) -> Int
  steps((i % w) * 3.0 / w - 2.0, (i / w) * 2.0 / h - 1.0)
end

def best(name: String, work: Fn(Int) -> Void)
  least = 1.0e9
  for round in 0...10
    start = clock()
    work(round)
    least = [least, clock() - start].sort[0]
  end
  print("#{name}: #{(least * 10000.0).round.to_f / 10.0} ms")
end

w = 1200
h = 800
one = Array.new(w * h, 0)
all = Array.new(w * h, 0)
best("for") do |_round|
  for i in 0...one.length
    one[i] = at(i, w, h)
  end
end
best("parallel for") do |_round|
  parallel for i in 0...all.length
    all[i] = at(i, w, h)
  end
end
assert(one.sum == all.sum)
