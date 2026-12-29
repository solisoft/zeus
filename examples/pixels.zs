# Image work for a page: zeus build examples/pixels.zs --wasm
#
# A canvas gives four bytes for each pixel: red, green, blue and opacity.

export def gray(pixels: Byte[])
  for i in 0...pixels.length / 4
    at = i * 4
    light = (pixels[at].to_i * 299 + pixels[at + 1].to_i * 587 + pixels[at + 2].to_i * 114) / 1000
    for k in at...at + 3
      pixels[k] = light.to_byte
    end
  end
end

# Each pixel becomes the mean of those around it, `radius` away at most, first
# along the rows and then along the columns.
export def blur(pixels: Byte[], width: Int, radius: Int)
  assert(width > 0 and width <= pixels.length and radius >= 0 and radius <= width and pixels.length % (width * 4) == 0)
  height = pixels.length / 4 / width
  for y in 0...height
    _smooth(pixels, y * width * 4, 4, width, radius)
  end
  for x in 0...width
    _smooth(pixels, x * 4, width * 4, height, radius)
  end
end

# One line of `count` pixels, each `step` bytes after the one before.
def _smooth(pixels: Byte[], first: Int, step: Int, count: Int, radius: Int)
  arena
    line = Array.new(count, 0)
    for channel in 0...4
      # What is around moves by one pixel at each turn: its sum, and how many.
      sum = 0
      around = 0
      for i in 0...count
        line[i] = pixels[first + i * step + channel].to_i
        if i < radius
          sum += line[i]
          around += 1
        end
      end
      for i in 0...count
        if i + radius < count
          sum += line[i + radius]
          around += 1
        end
        if i > radius
          sum -= line[i - radius - 1]
          around -= 1
        end
        pixels[first + i * step + channel] = (sum / around).to_byte
      end
    end
  end
end
