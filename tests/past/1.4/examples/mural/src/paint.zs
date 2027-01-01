# Pictures for a wall, in the colours of a theme. Each pixel is computed alone,
# on the graphics card, so a picture of any size is made in one go:
# zeus build src/paint.zs --lib
#
# The colours are mixed in Oklab, where the middle of two colours is what the eye
# expects: `l` is how light it is, `a` goes from green to red, `b` from blue to
# yellow.
struct Colour
  l: Float32
  a: Float32
  b: Float32
end

# What a picture is painted with. `deep` is a darker `base`.
struct Inks
  base: Colour
  deep: Colour
  light: Colour
  first: Colour
  second: Colour
  third: Colour
end

const SILK = 0
const RIDGES = 1
const CONTOURS = 2
const WAVES = 3
const STYLES = 5

def _mix(p: Colour, q: Colour, part: Float32) -> Colour
  t = part.clamp(0, 1)
  Colour.new(l: p.l + (q.l - p.l) * t, a: p.a + (q.a - p.a) * t, b: p.b + (q.b - p.b) * t)
end

def _shade(c: Colour, by: Float32) -> Colour
  Colour.new(l: c.l * by, a: c.a * by, b: c.b * by)
end

# From 0 to 1 while `x` goes from `low` to `high`, without a corner.
def _smooth(low: Float32, high: Float32, x: Float32) -> Float32
  t = ((x - low) / (high - low)).clamp(0, 1)
  t * t * (3 - 2 * t)
end

# A number of 16 bits that looks drawn at random. No step needs more than the 32
# bits that a card has for an `Int`.
def _scatter(x: Int, y: Int, seed: Int) -> Int
  h = ((x & 1023) * 12289 ^ (y & 1023) * 20693 ^ (seed & 4095) * 7919) & 65535
  h = (h ^ h >> 7) * 31013 & 65535
  h = (h ^ h >> 9) * 27449 & 65535
  h ^ h >> 8
end

# The number `which` of this seed, from 0 to 1.
def _dice(seed: Int, which: Int) -> Float32
  _scatter(which * 31 + 7, seed >> 12, seed).to_f32 / 65536
end

def _pull(column: Int, row: Int, seed: Int, x: Float32, y: Float32) -> Float32
  h = _scatter(column, row, seed)
  ((h & 255).to_f32 / 127.5 - 1) * x + ((h >> 8).to_f32 / 127.5 - 1) * y
end

# Hills and valleys without a pattern, about -0.7 to 0.7.
def _noise(x: Float32, y: Float32, seed: Int) -> Float32
  left = x.floor
  top = y.floor
  column = left.to_i
  row = top.to_i
  fx = x - left
  fy = y - top
  u = fx * fx * fx * (fx * (fx * 6 - 15) + 10)
  v = fy * fy * fy * (fy * (fy * 6 - 15) + 10)
  a = _pull(column, row, seed, fx, fy)
  b = _pull(column + 1, row, seed, fx - 1, fy)
  c = _pull(column, row + 1, seed, fx, fy - 1)
  d = _pull(column + 1, row + 1, seed, fx - 1, fy - 1)
  above = a + (b - a) * u
  above + (c + (d - c) * u - above) * v
end

# The same with smaller hills on the hills. Each layer is turned, so that the
# grid does not show.
def _hills(x: Float32, y: Float32, seed: Int, layers: Int) -> Float32
  let sum: Float32 = 0
  let part: Float32 = 0.6
  for i in 0...layers
    sum += _noise(x, y, seed + i * 17) * part
    turned = x * 1.62 - y * 1.18 + 3.7
    y = x * 1.18 + y * 1.62 + 1.9
    x = turned
    part *= 0.5
  end
  sum
end

# A cloth with folds: hills whose place is itself moved by hills.
struct Fold
  height: Float32
  drift: Float32
end

def _fold(x: Float32, y: Float32, seed: Int) -> Fold
  across = _hills(x * 0.55, y * 0.55, seed, 3)
  down = _hills(x * 0.55 + 5.2, y * 0.55 + 1.3, seed + 101, 3)
  height = _hills(x * 0.42 + across * 2.6, y * 0.42 + down * 2.6, seed + 202, 3)
  Fold.new(height: height, drift: across)
end

def _silk(x: Float32, y: Float32, seed: Int, inks: Inks) -> Colour
  # The threads run along a slope.
  turn = _dice(seed, 1) * 3.1416
  px = (x * Math.cos(turn) + y * Math.sin(turn)) * 0.8
  py = (y * Math.cos(turn) - x * Math.sin(turn)) * 1.5
  let e: Float32 = 0.006
  here = _fold(px, py, seed)
  slope_x = (_fold(px + e, py, seed).height - here.height) / e
  slope_y = (_fold(px, py + e, seed).height - here.height) / e
  size = (slope_x * slope_x * 2.6 + slope_y * slope_y * 2.6 + 1).sqrt
  lit = ((slope_x * 0.9 + slope_y * 1.1 + 0.75) / size / 1.6).clamp(0, 1)

  tone = _smooth(-0.34, 0.4, here.height)
  colour = _mix(inks.deep, inks.first, tone * 0.85)
  colour = _mix(colour, inks.second, _smooth(0.02, 0.42, here.drift) * 0.8)
  colour = _mix(colour, inks.third, _smooth(0.05, 0.42, -here.drift) * 0.55)
  colour = _mix(inks.deep, colour, 0.12 + lit * 1.05)
  _mix(colour, inks.light, lit.pow(9) * 0.42)
end

# Mountains one behind the other, and the haze between them. A light theme gets
# the day, where what is near is dark, and a dark one the night.
def _ridges(x: Float32, y: Float32, seed: Int, inks: Inks) -> Colour
  # Two colours far from each other are grey in their middle: stay near the first.
  haze = _mix(inks.first, inks.second, _dice(seed, 1) * 0.3)
  close = inks.deep
  sky = inks.base
  sun = inks.light
  if inks.base.l > 0.6
    close = _mix(haze, inks.light, 0.62)
    sky = _mix(inks.base, haze, 0.42)
    haze = _mix(inks.base, haze, 0.16)
    sun = inks.second
  end
  sun_x = (_dice(seed, 2) - 0.5) * 1.7
  sun_y = 0.22 + _dice(seed, 3) * 0.3
  far = ((x - sun_x) * (x - sun_x) + (y - sun_y) * (y - sun_y)).sqrt
  colour = _mix(haze, sky, _smooth(-0.25, 0.95, y) * 0.9)
  colour = _mix(colour, inks.second, 0.8 / (1 + far * far * 7) * (1.25 - inks.base.l))
  colour = _mix(colour, sun, _smooth(0.152, 0.148, far) * 0.9 + 0.1 / (1 + far * far * 60))

  for i in 0...7
    near = i.to_f32 / 6
    wide = 0.9 + near * 0.9
    top = 0.12 - near * 0.86 + _hills(x * wide + near * 43.8, near * 18.6 + 0.5, seed + i, 6) * (0.62 - near * 0.1)
    if y < top
      own = _mix(haze, close, 0.16 + near.pow(0.75) * 0.84)
      # The haze lies at the foot of the mountain.
      colour = _mix(own, haze, _smooth(0, 0.7, top - y) * 0.5 * (1 - near))
    end
  end
  colour
end

# A map of hills that are nowhere. `dot` is the size of a pixel.
def _contours(x: Float32, y: Float32, seed: Int, inks: Inks, dot: Float32) -> Colour
  px = x * 0.62 + _dice(seed, 1) * 40
  py = y * 0.62 + _dice(seed, 2) * 40
  let e: Float32 = 0.002
  let steps: Float32 = 26
  height = _hills(px, py, seed, 4) * steps
  slope_x = (_hills(px + e, py, seed, 4) * steps - height) / e * 0.62
  slope_y = (_hills(px, py + e, seed, 4) * steps - height) / e * 0.62
  slope = (slope_x * slope_x + slope_y * slope_y).sqrt + 0.001

  level = height.round
  apart = (height - level).abs / slope
  # Every fifth line is a strong one.
  strong = level.to_i % 5 == 0
  let wide: Float32 = 0.0011
  wide = 0.0023 if strong
  line = 1 - _smooth(wide - dot * 0.5, wide + dot * 0.7, apart)

  tone = (level / steps + 0.42).clamp(0, 0.84) / 0.84
  ground = _mix(inks.deep, inks.base, 0.3 + tone * 0.7)
  ground = _mix(ground, inks.first, tone * tone * 0.16)
  ink = _mix(inks.second, inks.first, _smooth(0.15, 0.55, tone))
  ink = _mix(ink, inks.third, _smooth(0.6, 0.95, tone))
  let force: Float32 = 0.5
  force = 0.95 if strong
  _mix(ground, ink, line * force)
end

def _wave(x: Float32, i: Int, seed: Int) -> Float32
  place = i.to_f32
  middle = (_dice(seed, 1) - 0.5) * 0.7
  away = x - middle
  calm = Math.exp(-away * away * 2.4)
  peak = _hills(x * 2.3 + place * 0.21, place * 0.19, seed, 5) + 0.13
  # What is below zero becomes flat, without a corner.
  peak = (peak + (peak * peak + 0.004).sqrt) / 2
  peak * calm * 0.95 + _noise(x * 9, place * 5.3, seed + 5) * 0.006
end

# Lines that hide those behind them.
def _waves(x: Float32, y: Float32, seed: Int, inks: Inks, dot: Float32) -> Colour
  ground = _mix(inks.deep, inks.base, _smooth(-1, 1, y))
  count = 44
  for i in 0...count
    row = -0.8 + i.to_f32 * 1.3 / count
    top = row + _wave(x, i, seed)
    away = y - top
    if away < 0.012
      slope = (_wave(x + 0.002, i, seed) - _wave(x - 0.002, i, seed)) / 0.004
      apart = away.abs / (1 + slope * slope).sqrt
      line = 1 - _smooth(0.0016 - dot * 0.5, 0.0016 + dot * 0.8, apart)
      if line > 0.02 or away < 0
        far = i.to_f32 / count
        ink = _mix(_mix(inks.second, inks.first, far * 2), inks.third, far * 2 - 1)
        ink = _mix(ink, inks.light, _smooth(0.12, 0.5, top - row) * 0.6)
        # Under its line, a wave lets a little of its colour show.
        under = _mix(ground, ink, 0.16 * Math.exp(-[-away, 0].max * 16))
        return _mix(under, ink, line)
      end
    end
  end
  ground
end

# A Julia set next to the edge where such sets fall into dust.
def _bloom(x: Float32, y: Float32, seed: Int, inks: Inks) -> Colour
  turn = 0.35 + _dice(seed, 1) * 5.6
  out = 1.03 + _dice(seed, 2) * 0.05
  cx = (Math.cos(turn) * 0.5 - Math.cos(turn * 2) * 0.25) * out
  cy = (Math.sin(turn) * 0.5 - Math.sin(turn * 2) * 0.25) * out
  lean = _dice(seed, 3) * 3.1416
  zx = (x * Math.cos(lean) - y * Math.sin(lean)) * 0.86
  zy = (x * Math.sin(lean) + y * Math.cos(lean)) * 0.86
  let nearest: Float32 = 9
  let size: Float32 = 0
  n = 0
  while n < 300 and size < 256
    turned = zx * zx - zy * zy + cx
    zy = zx * zy * 2 + cy
    zx = turned
    size = zx * zx + zy * zy
    nearest = [nearest, size].min
    n += 1
  end
  ground = _mix(inks.base, inks.deep, _smooth(0.3, 2, (x * x + y * y).sqrt))
  if size < 256
    return _mix(inks.deep, inks.second, _smooth(0.0, 0.5, nearest.sqrt) * 0.7)
  end

  # How many turns it took, with a part of one so that no step shows.
  turns = n.to_f32 + 1 - Math.log2(Math.log2(size) / 2)
  tone = (Math.log2([turns, 1].max) / 7.2).clamp(0, 1)
  colour = _mix(ground, inks.first, _smooth(0.32, 0.74, tone))
  colour = _mix(colour, inks.second, _smooth(0.62, 0.86, tone) * 0.9)
  # Arms, where the point came close to the middle on its way.
  colour = _mix(colour, inks.deep, _smooth(0.12, 0, nearest.sqrt) * 0.6)
  colour = _mix(colour, inks.third, _smooth(0.8, 0.98, tone) * 0.8)
  _mix(colour, inks.light, _smooth(0.9, 1.05, tone) * 0.8)
end

def _line_of(byte: Int) -> Float32
  part = byte.to_f32 / 255
  return part / 12.92 if part <= 0.04045

  ((part + 0.055) / 1.055).pow(2.4)
end

def _root(x: Float32) -> Float32
  [x, 0].max.pow(1.0 / 3)
end

# From red, green and blue in one number, as in 0x1a1b26.
def _colour(rgb: Int) -> Colour
  red = _line_of(rgb >> 16 & 255)
  green = _line_of(rgb >> 8 & 255)
  blue = _line_of(rgb & 255)
  l = _root(red * 0.4122215 + green * 0.5363325 + blue * 0.0514460)
  m = _root(red * 0.2119035 + green * 0.6806995 + blue * 0.1073970)
  s = _root(red * 0.0883025 + green * 0.2817188 + blue * 0.6299787)
  Colour.new(
    l: l * 0.2104543 + m * 0.7936178 - s * 0.0040720,
    a: l * 1.9779985 - m * 2.4285922 + s * 0.4505937,
    b: l * 0.0259040 + m * 0.7827718 - s * 0.8086758
  )
end

struct Light
  red: Float32
  green: Float32
  blue: Float32
end

def _light(c: Colour) -> Light
  l = c.l + c.a * 0.3963378 + c.b * 0.2158038
  m = c.l - c.a * 0.1055613 - c.b * 0.0638542
  s = c.l - c.a * 0.0894842 - c.b * 1.2914855
  l = l * l * l
  m = m * m * m
  s = s * s * s
  Light.new(
    red: l * 4.0767417 - m * 3.3077116 + s * 0.2309699,
    green: -l * 1.2684380 + m * 2.6097574 - s * 0.3413194,
    blue: -l * 0.0041961 - m * 0.7034186 + s * 1.7076147
  )
end

# `grain` is less than one step of a screen. Without it, the slow changes of a
# dark picture show as bands.
def _byte(part: Float32, grain: Float32) -> Int
  part = part.clamp(0, 1)
  let curve: Float32 = part * 12.92
  curve = part.pow(1 / 2.4) * 1.055 - 0.055 if part > 0.0031308
  (curve * 255 + grain).round.clamp(0, 255)
end

def _apart(p: Colour, q: Colour) -> Float32
  ((p.a - q.a) * (p.a - q.a) + (p.b - q.b) * (p.b - q.b)).sqrt
end

# `theme` has the background, the text, the accent, then the other colours. The
# accent leads, and the seed draws two others that do not look like it.
def _inks(theme: Int32[], seed: Int) -> Inks
  base = _colour(theme[0].to_i)
  first = _colour(theme[2].to_i)
  let others: Int[] = []
  for i in 3...theme.length
    others.push(i) if _apart(_colour(theme[i].to_i), first) > 0.045
  end
  second = first
  third = _colour(theme[1].to_i)
  if others.length > 0
    k = (_dice(seed, 21) * others.length).to_i
    second = _colour(theme[others[k]].to_i)
    k = (k + 1 + (_dice(seed, 22) * (others.length - 1)).to_i) % others.length
    third = _colour(theme[others[k]].to_i)
  end
  deep = if base.l < 0.6
    _shade(base, 0.62)
  else
    _shade(base, 0.93)
  end
  Inks.new(base: base, deep: deep, light: _colour(theme[1].to_i), first: first, second: second, third: third)
end

# How many styles there are.
export def styles() -> Int
  STYLES
end

# Fills `pixels`, row by row from the top, with 0xffRRGGBB. `fine` by `fine`
# points are computed in each one.
export def picture(pixels: Int32[], width: Int, style: Int, seed: Int, theme: Int32[], fine: Int)
  assert(width > 0 and pixels.length % width == 0, "the size")
  assert(style >= 0 and style < STYLES, "the style")
  assert(theme.length >= 3, "the theme")
  assert(fine >= 1 and fine <= 4, "the points in a pixel")
  height = pixels.length / width
  inks = _inks(theme, seed)
  # The height of a picture goes from -1 to 1, whatever its size.
  scale = 2.0.to_f32 / height
  dot = scale / fine
  gpu for row in 0...height
    for column in 0...width
      let red: Float32 = 0
      let green: Float32 = 0
      let blue: Float32 = 0
      for part in 0...fine * fine
        x = (column.to_f32 + ((part % fine).to_f32 + 0.5) / fine - width.to_f32 / 2) * scale
        y = (height.to_f32 / 2 - row.to_f32 - ((part / fine).to_f32 + 0.5) / fine) * scale
        colour = inks.base
        if style == SILK
          colour = _silk(x, y, seed, inks)
        elsif style == RIDGES
          colour = _ridges(x, y, seed, inks)
        elsif style == CONTOURS
          colour = _contours(x, y, seed, inks, dot)
        elsif style == WAVES
          colour = _waves(x, y, seed, inks, dot)
        else
          colour = _bloom(x, y, seed, inks)
        end
        light = _light(colour)
        red += light.red
        green += light.green
        blue += light.blue
      end
      count = (fine * fine).to_f32
      grain = _scatter(column, row, column >> 10 ^ row >> 10 ^ 77).to_f32 / 65536 - 0.5
      rgb = _byte(red / count, grain) << 16 | _byte(green / count, grain) << 8 | _byte(blue / count, grain)
      # 0xff above the colours, in a number that has a sign.
      pixels[row * width + column] = (rgb - 16777216).to_i32
    end
  end
end

test("the same number gives the same picture") do
  let theme: Int32[] = [0x1a1b26, 0xa9b1d6, 0x7aa2f7, 0xf7768e, 0x9ece6a, 0xe0af68]
  for style in 0...STYLES
    let a: Int32[] = Array.new(48 * 27, 0)
    let b: Int32[] = Array.new(48 * 27, 0)
    picture(a, 48, style, 7, theme, 1)
    picture(b, 48, style, 7, theme, 1)
    assert(a == b)
    picture(b, 48, style, 8, theme, 1)
    assert(a != b)
    # Every pixel is there, and nothing shows through it.
    assert(a.all? { |p| p.to_i >> 24 == -1 })
  end
end

test("a colour comes back as it was") do
  for rgb in [0x1a1b26, 0xffffff, 0x000000, 0x7aa2f7, 0xe0af68]
    light = _light(_colour(rgb))
    assert((_byte(light.red, 0) << 16 | _byte(light.green, 0) << 8 | _byte(light.blue, 0)) == rgb)
  end
end
