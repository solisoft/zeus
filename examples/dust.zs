# A face made of grains of marble, as the page of demos shows it:
# zeus build examples/dust.zs --wasm
#
# Each grain has a home in the picture. A spring pulls it there, the pointer
# pushes it away, and the air slows it down.
export def move(
  x: Float32[], y: Float32[], speed_x: Float32[], speed_y: Float32[],
  home_x: Float32[], home_y: Float32[], at_x: Float32, at_y: Float32, push: Float32
)
  count = x.length
  assert(y.length == count and speed_x.length == count and speed_y.length == count)
  assert(home_x.length == count and home_y.length == count)
  for i in 0...count
    across = x[i] - at_x
    down = y[i] - at_y
    # Strong next to the pointer, and nearly nothing further away.
    near = 1.0 / (across * across + down * down + 90.0)
    force = push * near * near
    speed_x[i] = (speed_x[i] + (home_x[i] - x[i]) * 0.012 + across * force) * 0.93
    speed_y[i] = (speed_y[i] + (home_y[i] - y[i]) * 0.012 + down * force) * 0.93
    x[i] = x[i] + speed_x[i]
    y[i] = y[i] + speed_y[i]
  end
end

# The light of all the grains, then the colour of each pixel. Grains that fall on
# the same pixel shine more.
export def draw(x: Float32[], y: Float32[], light: Float32[], pixels: Byte[], width: Int)
  assert(width > 0 and y.length == x.length and pixels.length == light.length * 4)
  height = light.length / width
  for i in 0...light.length
    # A trace stays behind what moves. It ends at zero: a processor is slow with
    # numbers that are nearly nothing.
    trace = light[i] * 0.55
    light[i] = if trace > 0.01
      trace
    else
      0
    end
  end
  for i in 0...x.length
    column = x[i].to_i
    row = y[i].to_i
    if column >= 0 and column < width and row >= 0 and row < height
      light[row * width + column] = light[row * width + column] + 0.34
    end
  end
  for i in 0...light.length
    bright = light[i] / (light[i] + 0.62)
    pixels[i * 4] = _byte(20.0 + bright * 330.0)
    pixels[i * 4 + 1] = _byte(26.0 + bright * 322.0)
    pixels[i * 4 + 2] = _byte(52.0 + bright * 290.0)
    pixels[i * 4 + 3] = 255
  end
end

def _byte(x: Float32) -> Byte
  return 255 if x > 255.0

  x.to_i.to_byte
end

# One impulse, with the same grains on both machines.
export def sample() -> Byte[]
  n = 150000
  let x: Float32[] = Array.new(n, 0)
  let y: Float32[] = Array.new(n, 0)
  let vx: Float32[] = Array.new(n, 0)
  let vy: Float32[] = Array.new(n, 0)
  let home_x: Float32[] = Array.new(n, 0)
  let home_y: Float32[] = Array.new(n, 0)
  for i in 0...n
    x[i] = (i * 7919 % 9973).to_f32 / 9973 * 420
    y[i] = (i * 3571 % 9967).to_f32 / 9967 * 260
    home_x[i] = x[i]
    home_y[i] = y[i]
  end
  move(x, y, vx, vy, home_x, home_y, 210, 130, 30000)
  let light: Float32[] = Array.new(420 * 260, 0)
  let pixels: Byte[] = Array.new(420 * 260 * 4, 0)
  draw(x, y, light, pixels, 420)
  pixels
end
