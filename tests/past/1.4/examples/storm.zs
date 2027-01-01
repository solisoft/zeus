# A stormy sky, as the page of demos shows it, on all the cores:
# zeus build examples/storm.zs --wasm
#
# Clouds are noise: a table of random numbers, smooth between its points, read
# again and again at smaller scales. The places where it is read are moved by
# more noise, and that gives the folds.
const SIDE = 256

def _noise(table: Float[], x: Float, y: Float) -> Float
  column = x.floor
  row = y.floor
  across = x - column
  down = y - row
  across = across * across * (3.0 - 2.0 * across)
  down = down * down * (3.0 - 2.0 * down)
  left = column & SIDE - 1
  right = column + 1 & SIDE - 1
  above = (row & SIDE - 1) * SIDE
  below = (row + 1 & SIDE - 1) * SIDE
  high = table[above + left] + (table[above + right] - table[above + left]) * across
  low = table[below + left] + (table[below + right] - table[below + left]) * across
  high + (low - high) * down
end

def _cloud(table: Float[], x: Float, y: Float, scales: Int) -> Float
  sum = 0.0
  part = 0.5
  for scale in 0...scales
    sum += _noise(table, x, y) * part
    x = x * 2.03 + 17.1
    y = y * 2.03 + 9.7
    part *= 0.53
  end
  sum
end

def _byte(x: Float) -> Byte
  return 0 if x < 0.0
  return 255 if x > 255.0

  x.to_i.to_byte
end

# `table` has 256 by 256 numbers from 0 to 1. The lightning is at `strike_x`,
# `strike_y`, in pixels, and lights the clouds around it. Pixels are bytes, four
# for each.
export def sky(pixels: Byte[], width: Int, table: Float[], time: Float, strike_x: Float, strike_y: Float, strength: Float)
  assert(width > 0 and table.length == SIDE * SIDE)
  height = pixels.length / 4 / width
  assert(height * width * 4 == pixels.length)
  step = 4.2 / width
  parallel for row in 0...height
    for column in 0...width
      x = column * step + time * 0.05
      y = row * step * 1.35
      fold_x = _cloud(table, x + time * 0.02, y, 3)
      fold_y = _cloud(table, x + 5.2, y + 1.3 - time * 0.03, 3)
      x += fold_x * 1.15
      y += fold_y * 1.15
      thick = _cloud(table, x * 1.3, y * 1.3, 7)
      # The moon is above, to the left: a side that rises towards it is bright.
      rise = thick - _cloud(table, x * 1.3 - 0.11, y * 1.3 - 0.16, 5)
      dense = ((thick - 0.33) * 3.0).clamp(0.0, 1.0)
      away_x = (column - strike_x) * step
      away_y = (row - strike_y) * step
      flash = strength / (1.0 + (away_x * away_x + away_y * away_y) * 3.5) * (0.12 + dense * 0.75 - rise * 1.2)
      light = dense * 0.30 + rise * 1.35 + 0.12 - row.to_f / height * 0.14
      at = (row * width + column) * 4
      pixels[at] = _byte(14.0 + light * 150.0 + flash * 245.0)
      pixels[at + 1] = _byte(18.0 + light * 168.0 + flash * 232.0)
      pixels[at + 2] = _byte(40.0 + light * 205.0 + flash * 180.0)
      pixels[at + 3] = 255
    end
  end
end

# Fix the noise, time and bolt for the comparison.
export def sample() -> Byte[]
  let table: Float[] = Array.new(SIDE * SIDE, 0)
  for i in 0...table.length
    table[i] = (i * 7919 % 9973).to_f / 9973.0
  end
  let pixels: Byte[] = Array.new(90 * 60 * 4, 0)
  sky(pixels, 90, table, 7.5, 40, 12, 1.5)
  pixels
end
