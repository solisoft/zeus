# A line of ink where the shade changes, and hatching in the shadows.
def _ink(light: Byte[], i: Int, width: Int) -> Byte
  x = i % width
  y = i / width
  left = [i - 1, i - x].max
  right = [i + 1, i - x + width - 1].min
  above = [i - width, x].max
  below = [i + width, light.length - width + x].min
  dx = (light[left].to_i - light[right].to_i).abs
  dy = (light[above].to_i - light[below].to_i).abs
  shade = light[i].to_i
  stroke = (x + y) % 6 * 42
  return 0 if shade < stroke or (shade < 80 and (x + width - y).abs % 6 == 0)
  [255 - (dx + dy) * 4, 0].max.to_byte
end

export def engrave(light: Byte[], width: Int, card: Bool) -> Byte[]
  assert(width > 0 and light.length % width == 0)
  let ink: Byte[] = Array.new(light.length, 0)
  if card
    gpu for i in 0...light.length
      ink[i] = _ink(light, i, width)
    end
  else
    for i in 0...light.length
      ink[i] = _ink(light, i, width)
    end
  end
  ink
end
