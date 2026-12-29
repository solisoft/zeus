# Float32: storage, arithmetic, conversions and text.
struct Pixel
  r: Float32
  on: Bool
  g: Float32
end

extern def sinf(x: Float32) -> Float32

const THIRD = 1.0 / 3.0

def mix(a: Float32, b: Float32) -> Float32
  a * 0.25 + b * (1.0 - 0.25)
end

let xs: Float32[] = [1, 2.5, 0.1]
print(xs[0], xs[1], xs[2], "#{xs[2]}")
print(xs[2].to_f, 0.1.to_f32, 16777217.to_f32, 200.to_byte.to_f32)
print(xs[1] * 3, xs[1] * THIRD, xs[1].to_f * THIRD, 7.5.to_f32 % 2)
print(mix(1, 2), sinf(0.0), -xs[1], (-xs[1]).abs, 2.0.to_f32.sqrt)
print(xs[1].round, xs[1].floor, (-xs[1]).ceil, xs[1].to_i)
print(xs[2] == 0.1, xs[2] < 0.2, xs[2].to_f == 0.1)

xs[0] += 0.5
xs.push(4)
xs.push(0.3.to_f32)
p = Pixel.new(1.5, true, 2)
p.r *= 3
copy = p.with(g: 0.5)
print(xs[0], xs.pop, xs.length, p.r + p.g, copy.g, copy.on)

wide = 0.0
wide += xs[2]
rows = [[xs[0], 1.0], [2, xs[2]]]
print(wide, rows[1][1], [xs[1], 0.1.to_f][0])
print(1.0e30.to_f32, 1.0e-10.to_f32, 1.0e300.to_f32, (0.0 / 0.0).to_f32)
