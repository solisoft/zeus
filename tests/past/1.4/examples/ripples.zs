# Waves on a picture, as the page about WebAssembly shows them:
# zeus build examples/ripples.zs --wasm
#
# A wave goes by itself: the height of a point now and before gives the next one.
export def move(now: Float32[], before: Float32[], width: Int)
  assert(width > 0 and width <= now.length)
  height = now.length / width
  assert(before.length == now.length and height * width == now.length)
  for y in 1...height - 1
    for x in 1...width - 1
      at = y * width + x
      around = now[at - 1] + now[at + 1] + now[at - width] + now[at + width]
      before[at] = (around * 0.5 - before[at]) * 0.985
    end
  end
end

# The picture seen through the water: a slope moves what is behind it, and
# shines or darkens. Pixels are bytes, four for each.
export def draw(water: Float32[], picture: Byte[], pixels: Byte[], width: Int)
  assert(width > 0 and width <= water.length)
  height = water.length / width
  assert(picture.length == water.length * 4 and pixels.length == picture.length)
  for y in 1...height - 1
    for x in 1...width - 1
      at = y * width + x
      across = water[at - 1] - water[at + 1]
      down = water[at - width] - water[at + width]
      from = (_within(y + down.to_i, height) * width + _within(x + across.to_i, width)) * 4
      light = (across + down).to_i
      for k in 0...3
        pixels[at * 4 + k] = _byte(picture[from + k].to_i + light)
      end
      pixels[at * 4 + 3] = 255
    end
  end
end

def _within(n: Int, size: Int) -> Int
  return 0 if n < 0
  return size - 1 if n >= size

  n
end

def _byte(n: Int) -> Byte
  return 0 if n < 0
  return 255 if n > 255

  n.to_byte
end

# A repeatable scene for the browser and the server.
export def sample() -> Byte[]
  let a: Float32[] = Array.new(5400, 0)
  let b: Float32[] = Array.new(5400, 0)
  let picture: Byte[] = Array.new(21600, 0)
  let pixels: Byte[] = Array.new(21600, 0)
  for i in 0...picture.length
    picture[i] = (i * 13 % 251).to_byte
  end
  a[2745] = 300
  for i in 0...10
    move(a, b, 90)
    move(b, a, 90)
  end
  draw(a, picture, pixels, 90)
  pixels
end
