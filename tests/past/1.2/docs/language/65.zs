def turns(x: Float32, y: Float32) -> Int
  let a: Float32 = 0
  let b: Float32 = 0
  n = 0
  while n < 256 and a * a + b * b < 4
    let next_a: Float32 = a * a - b * b + x
    b = a * b * 2 + y
    a = next_a
    n += 1
  end
  n
end

def mandelbrot(width: Int, height: Int) -> Int[]
  out = Array.new(width * height, 0)
  gpu for i in 0...width * height
    x = (i % width).to_f32 * 3 / width - 2
    y = (i / width).to_f32 * 2 / height - 1
    out[i] = turns(x, y)
  end
  out
end

print(mandelbrot(4, 3))
