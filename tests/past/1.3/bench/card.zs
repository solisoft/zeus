# Two loops for the graphics card, on two tables that stay there. With
# ZEUS_CARD=off the cores run them.
def product(a: Float32[], b: Float32[], out: Float32[], n: Int)
  gpu for i in 0...n
    for j in 0...n
      let sum: Float32 = 0
      for k in 0...n
        sum += a[i * n + k] * b[k * n + j]
      end
      out[i * n + j] = sum
    end
  end
end

# The same in the order that suits the cores: they add whole rows.
def product_of_rows(a: Float32[], b: Float32[], out: Float32[], n: Int)
  parallel for i in 0...n
    for j in 0...n
      out[i * n + j] = 0
    end
    for k in 0...n
      x = a[i * n + k]
      for j in 0...n
        out[i * n + j] += x * b[k * n + j]
      end
    end
  end
end

def steps(cx: Float32, cy: Float32) -> Int
  let x: Float32 = 0
  let y: Float32 = 0
  for n in 0...300
    a = x * x
    b = y * y
    return n if a + b > 4

    y = x * y * 2 + cy
    x = a - b + cx
  end
  300
end

def mandelbrot(out: Int32[], w: Int, h: Int)
  gpu for row in 0...h
    for column in 0...w
      out[row * w + column] = steps(column.to_f32 * 3 / w - 2, row.to_f32 * 2 / h - 1).to_i32
    end
  end
end

# The time of one, when many follow each other and the cores read the last
# answer. A card at rest needs a while to reach its full speed.
def best(name: String, work: Fn(Int) -> Int)
  work(1)
  start = clock()
  work(1)
  count = (0.2 / (clock() - start)).to_i.clamp(1, 200)
  least = 1.0e9
  answer = 0
  for round in 0...8
    start = clock()
    answer = work(count)
    least = [least, clock() - start].min
  end
  print("#{name}: #{(least * 1000.0 / count).round(2)} ms, #{answer}")
end

n = 1024
let a: Float32[] = Array.new(n * n, 0)
let b: Float32[] = Array.new(n * n, 0)
for i in 0...n * n
  a[i] = (i % 7).to_f32 / 7
  b[i] = (i % 5).to_f32 / 5
end
let c: Float32[] = Array.new(n * n, 0)
best("product, rows") do |count|
  for turn in 0...count
    product_of_rows(a, b, c, n)
  end
  c[n].round
end
best("product") do |count|
  for turn in 0...count
    product(a, b, c, n)
  end
  c[n].round
end
w = 1920
h = 1080
let turns: Int32[] = Array.new(w * h, 0)
best("mandelbrot") do |count|
  for turn in 0...count
    mandelbrot(turns, w, h)
  end
  turns[w * h / 2 + w / 2].to_i
end
