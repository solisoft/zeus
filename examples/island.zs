# An island in the sea, that rain carves while you look at it.
#
# The land is a square of heights, where 1 is as high as `RISE` squares are wide,
# and the sea is at 0. A drop runs down the slope, takes earth where it is fast
# and leaves it where it is slow: the valleys come from that and nothing else.
# https://zeus.solisoft.net/docs/island runs it in a browser and from Soli.

const RISE = 100.0
# How narrow the view is, and where the horizon stands in the picture.
const LENS = 1.15
const LEVEL = 0.26

def _low(a: Float, b: Float) -> Float
  return a if a < b

  b
end

def _high(a: Float, b: Float) -> Float
  return a if a > b

  b
end

def _mix(a: Float, b: Float, by: Float) -> Float
  a + (b - a) * by
end

# 0 before `from`, 1 after `to`, and smooth between the two.
def _step(from: Float, to: Float, x: Float) -> Float
  t = _low(_high((x - from) / (to - from), 0.0), 1.0)
  t * t * (3.0 - 2.0 * t)
end

# A number from 0 to 1 for each point of a grid, always the same.
def _chance(x: Int, y: Int, seed: Int) -> Float
  h = (x * 374_761_393 + y * 668_265_263 + seed * 144_665) & 0x7fffffff
  h = ((h ^ (h >> 13)) * 1_274_126_177) & 0x7fffffff
  ((h ^ (h >> 16)) & 0xffffff).to_f / 16_777_216.0
end

def _noise(x: Float, y: Float, seed: Int) -> Float
  i = x.floor.to_i
  j = y.floor.to_i
  u = x - i.to_f
  v = y - j.to_f
  u = u * u * (3.0 - 2.0 * u)
  v = v * v * (3.0 - 2.0 * v)
  above = _mix(_chance(i, j, seed), _chance(i + 1, j, seed), u)
  below = _mix(_chance(i, j + 1, seed), _chance(i + 1, j + 1, seed), u)
  _mix(above, below, v)
end

# ---- the land ---------------------------------------------------------------

# A new island, with soft hills: no rain has fallen yet.
export def rise(land: Float32[], side: Int, seed: Int)
  assert(land.length == side * side)
  for j in 0...side
    for i in 0...side
      x = i.to_f / side.to_f * 2.0 - 1.0
      y = j.to_f / side.to_f * 2.0 - 1.0
      bend = _noise(x * 2.2 + 40.0, y * 2.2 + 40.0, seed) - 0.5
      turn = _noise(x * 2.2 + 80.0, y * 2.2 + 10.0, seed) - 0.5
      a = (x + bend * 0.7) * 1.05
      b = (y + turn * 0.7) * 1.35
      shore = 1.0 - _step(0.10, 0.95, (a * a + b * b).sqrt)
      # Crests, where two slopes of the noise meet.
      crest = 1.0 - (_noise(x * 2.4 + 7.0, y * 2.4 + 7.0, seed + 1) * 2.0 - 1.0).abs
      hills = crest * crest * 0.60 + _noise(x * 6.0 + 3.0, y * 6.0 + 3.0, seed + 2) * 0.26 + _noise(x * 13.0 + 5.0, y * 13.0 + 5.0, seed + 4) * 0.10
      grain = _noise(x * 42.0 + 90.0, y * 42.0 + 90.0, seed + 3) * 0.014
      # The edge of the square is always under the sea.
      edge = _step(0.70, 1.0, _high(x.abs, y.abs))
      land[j * side + i] = (shore * (0.10 + hills * 0.95 * (0.35 + 0.65 * shore)) - 0.09 + grain * shore - edge * 0.14).to_f32
    end
  end
end

# Pulls the land up around a point.
export def pull(land: Float32[], side: Int, x: Float, y: Float, wide: Float, by: Float)
  assert(land.length == side * side)
  for j in [0, (y - wide * 2.5).to_i].max...[side, (y + wide * 2.5).to_i].min
    for i in [0, (x - wide * 2.5).to_i].max...[side, (x + wide * 2.5).to_i].min
      dx = (i.to_f - x) / wide
      dy = (j.to_f - y) / wide
      far = dx * dx + dy * dy
      more = by * Math.exp(-far * 1.4) * (0.7 + 0.6 * _noise(i.to_f * 0.11, j.to_f * 0.11, 5))
      h = land[j * side + i].to_f
      # The higher it is, the harder: a mountain does not go through the sky.
      land[j * side + i] = (h + more * _high(0.0, 1.0 - h / 0.95)).to_f32
    end
  end
end

# What was wet dries a little.
export def dry(wet: Float32[], by: Float)
  keeps = (1.0 - by).to_f32
  for i in 0...wet.length
    wet[i] *= keeps
  end
end

# Lets drops fall, one after the other. `wet` remembers where they ran.
export def rain(land: Float32[], wet: Float32[], side: Int, drops: Int, seed: Int)
  assert(side > 16 and land.length == side * side and wet.length == land.length)
  dice = (seed * 7_919 + 12_345) % 2_147_483_648
  for _drop in 0...drops
    dice = (dice * 1_103_515_245 + 12_345) % 2_147_483_648
    x = 4.0 + dice.to_f / 2_147_483_648.0 * (side - 9).to_f
    dice = (dice * 1_103_515_245 + 12_345) % 2_147_483_648
    y = 4.0 + dice.to_f / 2_147_483_648.0 * (side - 9).to_f
    goes_x = 0.0
    goes_y = 0.0
    speed = 1.0
    water = 1.0
    earth = 0.0
    for _turn in 0...64
      i = x.to_i
      j = y.to_i
      u = x - i.to_f
      v = y - j.to_f
      at = j * side + i
      a = land[at].to_f
      b = land[at + 1].to_f
      c = land[at + side].to_f
      d = land[at + side + 1].to_f
      height = (a * (1.0 - u) + b * u) * (1.0 - v) + (c * (1.0 - u) + d * u) * v
      if height < -0.004
        # In the sea: what it carries makes a beach, a little under the water.
        land[at] = (a + _low(earth, 0.02) * 0.2).to_f32 if a < -0.006
        break
      end
      # Downhill, and a little in the direction it had.
      goes_x = goes_x * 0.06 - ((b - a) * (1.0 - v) + (d - c) * v) * 0.94
      goes_y = goes_y * 0.06 - ((c - a) * (1.0 - u) + (d - b) * u) * 0.94
      long = (goes_x * goes_x + goes_y * goes_y).sqrt
      break if long < 0.0000001

      goes_x /= long
      goes_y /= long
      x += goes_x
      y += goes_y
      break if x < 4.0 or y < 4.0 or x > (side - 5).to_f or y > (side - 5).to_f

      i = x.to_i
      j = y.to_i
      u = x - i.to_f
      v = y - j.to_f
      to = j * side + i
      next_height = (land[to].to_f * (1.0 - u) + land[to + 1].to_f * u) * (1.0 - v) + (land[to + side].to_f * (1.0 - u) + land[to + side + 1].to_f * u) * v
      falls = next_height - height
      room = _high(-falls, 0.0005) * speed * water * 5.0
      if earth > room or falls > 0.0
        # Too much earth, or a hollow to fill.
        leaves = (earth - room) * 0.3
        leaves = _low(falls, earth) if falls > 0.0
        earth -= leaves
        u = x - goes_x - (at % side).to_f
        v = y - goes_y - (at / side).to_f
        land[at] = (land[at].to_f + leaves * (1.0 - u) * (1.0 - v)).to_f32
        land[at + 1] = (land[at + 1].to_f + leaves * u * (1.0 - v)).to_f32
        land[at + side] = (land[at + side].to_f + leaves * (1.0 - u) * v).to_f32
        land[at + side + 1] = (land[at + side + 1].to_f + leaves * u * v).to_f32
      else
        takes = _low((room - earth) * 0.28, -falls)
        earth += takes
        # From the ground around, more in the middle.
        for q in -2..2
          for p in -2..2
            far = p * p + q * q
            next if far > 5

            share = 0.14
            share = 0.08 if far == 1
            share = 0.06 if far == 2
            share = 0.045 if far == 4
            share = 0.015 if far == 5
            k = at + q * side + p
            land[k] = (land[k].to_f - takes * share).to_f32
          end
        end
      end
      wet[to] = (wet[to].to_f + water * 0.05).to_f32
      speed = _low(_high(speed * speed - falls * 4.0, 0.0), 9.0).sqrt
      water *= 0.985
    end
  end
end

# ---- the light --------------------------------------------------------------

struct Sun
  x: Float
  y: Float
  z: Float
  # Its colour, that of the light from the sky, and that of the air far away.
  red: Float
  green: Float
  blue: Float
  sky_red: Float
  sky_green: Float
  sky_blue: Float
  haze_red: Float
  haze_green: Float
  haze_blue: Float
end

# From 6 in the morning to 20 in the evening.
def _sun(hour: Float) -> Sun
  day = (hour - 6.0) / 14.0
  turn = -0.5 + day * 3.9
  high = Math.sin(day * 3.14159265) * 0.80 + 0.045
  flat = (1.0 - high * high).sqrt
  noon = _step(0.02, 0.60, high)
  Sun.new(
    x: Math.cos(turn) * flat,
    y: Math.sin(turn) * flat,
    z: high,
    red: _mix(3.3, 2.5, noon),
    green: _mix(1.25, 2.2, noon),
    blue: _mix(0.32, 1.75, noon),
    sky_red: _mix(0.13, 0.12, noon),
    sky_green: _mix(0.16, 0.24, noon),
    sky_blue: _mix(0.34, 0.50, noon),
    haze_red: _mix(0.62, 0.26, noon),
    haze_green: _mix(0.29, 0.40, noon),
    haze_blue: _mix(0.21, 0.60, noon)
  )
end

# Clouds, on a square that goes on from one side to the other.
export def gather(clouds: Float32[], side: Int, seed: Int)
  assert(clouds.length == side * side and side % 128 == 0)
  for j in 0...side
    for i in 0...side
      total = 0.0
      cells = 4
      weight = 0.5
      for octave in 0...6
        x = i.to_f / side.to_f * cells.to_f
        y = j.to_f / side.to_f * cells.to_f
        a = x.to_i
        b = y.to_i
        u = x - a.to_f
        v = y - b.to_f
        u = u * u * (3.0 - 2.0 * u)
        v = v * v * (3.0 - 2.0 * v)
        c = (a + 1) % cells
        d = (b + 1) % cells
        k = seed + octave
        total += weight * _mix(_mix(_chance(a, b, k), _chance(c, b, k), u), _mix(_chance(a, d, k), _chance(c, d, k), u), v)
        weight *= 0.52
        cells *= 2
      end
      clouds[j * side + i] = _step(0.44, 0.74, total).to_f32
    end
  end
end

def _cloud(clouds: Float32[], wide: Int, x: Float, y: Float) -> Float
  a = x - (x / wide.to_f).floor * wide.to_f
  b = y - (y / wide.to_f).floor * wide.to_f
  i = a.to_i % wide
  j = b.to_i % wide
  u = a - a.to_i.to_f
  v = b - b.to_i.to_f
  k = (i + 1) % wide
  m = (j + 1) % wide
  _mix(_mix(clouds[j * wide + i].to_f, clouds[j * wide + k].to_f, u), _mix(clouds[m * wide + i].to_f, clouds[m * wide + k].to_f, u), v)
end

# The colour of each square in the light of an hour: red, green, blue, and how
# much sun it has. The clouds pass over the land too.
export def shade(land: Float32[], wet: Float32[], clouds: Float32[], look: Float32[], side: Int, hour: Float, time: Float)
  assert(land.length == side * side and wet.length == land.length and look.length == land.length * 4)
  wide = clouds.length.to_f.sqrt.to_i
  assert(wide * wide == clouds.length and wide > 0)
  sun = _sun(hour)
  # The height of the shadow over each square, from the side of the sun on.
  let dark: Float32[] = Array.new(side * side, -1.0)
  across = sun.x.abs >= sun.y.abs
  along = _high(sun.x.abs, sun.y.abs)
  leans = sun.y / along
  leans = sun.x / along unless across
  ahead = sun.y > 0.0
  ahead = sun.x > 0.0 if across
  drop = sun.z / along / RISE
  for m in 0...side
    a = m
    a = side - 1 - m if ahead
    before = a - 1
    before = a + 1 if ahead
    for b in 0...side
      at = a * side + b
      at = b * side + a if across
      h = _high(land[at].to_f, 0.0)
      shadow = -1.0
      if m > 0
        from = _low(_high(b.to_f + leans, 0.0), (side - 2).to_f + 0.999)
        k = from.to_i
        part = from - k.to_f
        one = before * side + k
        two = one + 1
        if across
          one = k * side + before
          two = one + side
        end
        shadow = _mix(dark[one].to_f, dark[two].to_f, part) - drop
      end
      look[at * 4 + 3] = (1.0 - _step(-0.004, 0.012, shadow - h)).to_f32
      dark[at] = _high(shadow, h).to_f32
    end
  end

  parallel for j in 2...side - 2
    for i in 2...side - 2
      at = j * side + i
      h = land[at].to_f
      if h < -0.002
        # The square ends in the open sea, and its shadows a little before.
        ends = _step(0.76, 0.98, _high((i * 2 - side).abs.to_f, (j * 2 - side).abs.to_f) / side.to_f)
        look[at * 4 + 3] = _mix(look[at * 4 + 3].to_f, 1.0, ends).to_f32
        next
      end
      over = 1.0 - 0.72 * _cloud(clouds, wide, i.to_f * 0.5 + time * 5.0, j.to_f * 0.5 + time * 2.0)
      look[at * 4 + 3] = (look[at * 4 + 3].to_f * over).to_f32
      dx = (land[at + 1] - land[at - 1]).to_f * 0.5 * RISE
      dy = (land[at + side] - land[at - side]).to_f * 0.5 * RISE
      up = 1.0 / (1.0 + dx * dx + dy * dy).sqrt
      lit = _high((sun.z - dx * sun.x - dy * sun.y) * up, 0.0) * look[at * 4 + 3].to_f
      # Hollows are darker, crests are lighter.
      around = (land[at + 2] + land[at - 2] + land[at + 2 * side] + land[at - 2 * side]).to_f * 0.25
      open = _low(_high(1.0 + (h - around) * 24.0, 0.30), 1.25)

      patch = _noise(i.to_f * 0.07, j.to_f * 0.07, 11) * 0.65 + _noise(i.to_f * 0.5, j.to_f * 0.5, 12) * 0.35
      dot = _chance(i, j, 13)
      # Limestone, with olive groves and scrub where the slope lets them grow.
      red = 0.34 + patch * 0.16
      green = 0.27 + patch * 0.14
      blue = 0.20 + patch * 0.12
      grows = _step(0.58, 0.80, up + (patch - 0.5) * 0.3) * (1.0 - _step(0.30, 0.50, h + (patch - 0.5) * 0.16))
      red = _mix(red, 0.105 + patch * 0.10, grows)
      green = _mix(green, 0.135 + patch * 0.085, grows)
      blue = _mix(blue, 0.030 + patch * 0.020, grows)
      if grows > 0.4 and dot < 0.32 and patch > 0.36
        red *= 0.42
        green *= 0.52
        blue *= 0.55
      end
      # Snow stays high up, where it is not too steep.
      snow = _step(0.50, 0.60, h + (patch - 0.5) * 0.10) * _step(0.42, 0.66, up)
      red = _mix(red, 0.80, snow)
      green = _mix(green, 0.84, snow)
      blue = _mix(blue, 0.92, snow)
      sand = (1.0 - _step(0.007, 0.020, h)) * _step(0.72, 0.90, up)
      red = _mix(red, 0.62, sand)
      green = _mix(green, 0.50, sand)
      blue = _mix(blue, 0.32, sand)
      river = _step(1.8, 5.0, wet[at].to_f) * 0.85
      red = _mix(red, 0.05, river)
      green = _mix(green, 0.17, river)
      blue = _mix(blue, 0.24, river)

      sky = (0.35 + 0.65 * up) * open
      look[at * 4] = (red * (sun.red * lit * open + sun.sky_red * sky)).to_f32
      look[at * 4 + 1] = (green * (sun.green * lit * open + sun.sky_green * sky)).to_f32
      look[at * 4 + 2] = (blue * (sun.blue * lit * open + sun.sky_blue * sky)).to_f32
    end
  end
end

# ---- the picture ------------------------------------------------------------

const TONES = 4096

# How bright a screen shows a light, from 0 to 8: soft in the lights and deep in
# the shadows, as on film.
def _film -> Byte[]
  let tones: Byte[] = Array.new(TONES, 0)
  for i in 0...TONES
    x = (i.to_f / TONES.to_f) * (i.to_f / TONES.to_f) * 8.0
    y = x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14)
    tones[i] = (_low(_high(y, 0.0), 1.0).pow(0.4545) * 255.0).to_i.to_byte
  end
  tones
end

def _tone(tones: Byte[], x: Float) -> Byte
  tones[((_low(_high(x, 0.0), 7.99) * 0.125).sqrt * TONES.to_f).to_i]
end

# What the eye sees: `turn` around the island, `up` over the sea and `far` from
# its middle, both in squares. `time` moves the waves.
export def view(land: Float32[], look: Float32[], clouds: Float32[], pixels: Byte[], side: Int, width: Int, height: Int, turn: Float, up: Float, far: Float, hour: Float, time: Float)
  assert(land.length == side * side and look.length == land.length * 4 and pixels.length == width * height * 4)
  wide = clouds.length.to_f.sqrt.to_i
  assert(wide * wide == clouds.length and wide > 0)
  sun = _sun(hour)
  tones = _film()
  middle = side.to_f * 0.5
  ahead_x = -Math.cos(turn)
  ahead_y = -Math.sin(turn)
  eye_x = middle - ahead_x * far
  eye_y = middle - ahead_y * far
  lens = width.to_f * LENS
  level = height.to_f * LEVEL
  last = (side - 4).to_f

  parallel for column in 0...width
    aside = (column.to_f - width.to_f * 0.5) / lens
    go_x = ahead_x - ahead_y * aside
    go_y = ahead_y + ahead_x * aside
    long = (1.0 + aside * aside).sqrt
    toward = (go_x * sun.x + go_y * sun.y) / long
    warm = _high(toward, 0.0)
    warm *= warm
    warm *= warm * 0.30
    haze_red = sun.haze_red + sun.red * warm
    haze_green = sun.haze_green + sun.green * warm
    haze_blue = sun.haze_blue + sun.blue * warm
    for row in 0...height
      pixels[(row * width + column) * 4 + 3] = 0
    end

    # The land, from near to far. `top` is the highest pixel that is taken, and
    # `low` the lowest that shows the land upside down, in the sea.
    top = height
    low = 0
    red = 0.0
    green = 0.0
    blue = 0.0
    t = _high(far - side.to_f * 0.72, 4.0)
    while t < far + side.to_f * 0.72
      x = eye_x + go_x * t
      y = eye_y + go_y * t
      t += 0.42 + t * 0.0010
      next if x < 4.0 or y < 4.0 or x > last or y > last

      i = x.to_i
      j = y.to_i
      u = x - i.to_f
      v = y - j.to_f
      at = j * side + i
      h = (land[at].to_f * (1.0 - u) + land[at + 1].to_f * u) * (1.0 - v) + (land[at + side].to_f * (1.0 - u) + land[at + side + 1].to_f * u) * v
      line = level + (up - _high(h, 0.0) * RISE) * lens / t
      stop = [line.ceil.to_i, 0].max
      if h <= 0.0
        top = [top, stop].min
        low = 0
        next
      end
      under = [(level + (up + h * RISE) * lens / t).to_i, height].min
      low = [low, top].max if low == 0
      next if stop >= top and under <= low

      w1 = (1.0 - u) * (1.0 - v)
      w2 = u * (1.0 - v)
      w3 = (1.0 - u) * v
      w4 = u * v
      a = at * 4
      b = a + side * 4
      air = _step(side.to_f * 0.5, side.to_f * 6.0, t) * 0.9
      new_red = _mix(look[a].to_f * w1 + look[a + 4].to_f * w2 + look[b].to_f * w3 + look[b + 4].to_f * w4, haze_red, air)
      new_green = _mix(look[a + 1].to_f * w1 + look[a + 5].to_f * w2 + look[b + 1].to_f * w3 + look[b + 5].to_f * w4, haze_green, air)
      new_blue = _mix(look[a + 2].to_f * w1 + look[a + 6].to_f * w2 + look[b + 2].to_f * w3 + look[b + 6].to_f * w4, haze_blue, air)
      if stop < top
        for row in stop...top
          dot = (row * width + column) * 4
          pixels[dot] = _tone(tones, new_red)
          pixels[dot + 1] = _tone(tones, new_green)
          pixels[dot + 2] = _tone(tones, new_blue)
          pixels[dot + 3] = 255
        end
        top = stop
      end
      if under > low
        for row in [low, 0].max...under
          dot = (row * width + column) * 4
          next if pixels[dot + 3] != 0

          pixels[dot] = _tone(tones, new_red)
          pixels[dot + 1] = _tone(tones, new_green)
          pixels[dot + 2] = _tone(tones, new_blue)
          pixels[dot + 3] = 1
        end
        low = under
      end
    end

    for row in 0...height
      at = (row * width + column) * 4
      next if pixels[at + 3] == 255

      below = row.to_f - level
      if below < 0.6
        # The sky, with the sun behind the clouds or beside them.
        rises = -below / lens / long + 0.0001
        near = 1.0 / (1.0 + rises * rises).sqrt
        close = _high((toward + rises * sun.z) * near, 0.0)
        glow = close * close
        glow *= glow
        glow *= glow
        halo = glow * glow
        halo *= halo
        halo *= halo
        disc = halo * halo
        disc *= disc
        disc *= disc
        reach = 26.0 / (rises + 0.05)
        cover = _cloud(clouds, wide, go_x / long * reach + time * 2.2, go_y / long * reach + time * 0.9)
        behind = _cloud(clouds, wide, go_x / long * reach + sun.x * 14.0 + time * 2.2, go_y / long * reach + sun.y * 14.0 + time * 0.9)
        cover *= _step(0.0, 0.10, rises) * 0.95
        deep = _step(0.0, 0.30, rises)
        bright = (1.0 - behind) * 0.9 + 0.1
        clear_red = _mix(haze_red, sun.sky_red * 0.55, deep) + sun.red * (glow * 0.12 * deep + halo * 0.35 + disc * 7.0)
        clear_green = _mix(haze_green, sun.sky_green * 0.75, deep) + sun.green * (glow * 0.12 * deep + halo * 0.35 + disc * 7.0)
        clear_blue = _mix(haze_blue, sun.sky_blue * 1.05, deep) + sun.blue * (glow * 0.12 * deep + halo * 0.35 + disc * 7.0)
        pixels[at] = _tone(tones, _mix(clear_red, sun.sky_red * 0.55 + sun.red * bright * (0.16 + glow * 0.35), cover))
        pixels[at + 1] = _tone(tones, _mix(clear_green, sun.sky_green * 0.55 + sun.green * bright * (0.16 + glow * 0.35), cover))
        pixels[at + 2] = _tone(tones, _mix(clear_blue, sun.sky_blue * 0.55 + sun.blue * bright * (0.16 + glow * 0.35), cover))
        pixels[at + 3] = 255
        next
      end

      # The sea.
      t = up * lens / below
      x = eye_x + go_x * t
      y = eye_y + go_y * t
      calm = 1.0 / (1.0 + t * 0.0035)
      # Two slopes of the same noise as the clouds, small and quick: waves.
      wave_x = (_cloud(clouds, wide, x * 1.9 + time * 9.0, y * 1.1) - _cloud(clouds, wide, x * 1.7 + 90.0, y * 1.3 - time * 8.0)) * 0.10 * calm
      wave_y = (_cloud(clouds, wide, x * 1.3 + 40.0, y * 1.9 + time * 7.0) - _cloud(clouds, wide, x * 1.2 - time * 7.0, y * 1.7 + 30.0)) * 0.10 * calm
      down = up / (t * t * long * long + up * up).sqrt
      gaze = 1.0 - _low(_high(down + wave_x * go_x + wave_y * go_y, 0.0), 1.0)
      mirror = gaze * gaze
      mirror = 0.03 + 0.85 * mirror * mirror * gaze
      deep = 1.0
      lit = 1.0
      foam = 0.0
      if x >= 4.0 and y >= 4.0 and x <= last and y <= last
        k = y.to_i * side + x.to_i
        u = x - x.to_i.to_f
        v = y - y.to_i.to_f
        h = (land[k].to_f * (1.0 - u) + land[k + 1].to_f * u) * (1.0 - v) + (land[k + side].to_f * (1.0 - u) + land[k + side + 1].to_f * u) * v
        deep = _step(-0.012, 0.075, -h)
        lit = 0.45 + look[k * 4 + 3].to_f * 0.55
        # Waves come to the shore one after the other.
        beat = Math.sin(-h * 420.0 + time * 1.8 + wave_x * 60.0) * 0.5 + 0.5
        foam = (1.0 - _step(0.002, 0.016, -h)) * (0.25 + 0.75 * beat)
      end
      # What it mirrors: the land upside down, broken by the waves, or the sky.
      seen_red = haze_red * 0.75
      seen_green = haze_green * 0.80
      seen_blue = haze_blue * 0.95
      slip = [row + (wave_y.abs * 70.0).to_i, height - 1].min
      from = (slip * width + column) * 4
      if pixels[from + 3] == 1
        seen_red = pixels[from].to_f / 255.0
        seen_green = pixels[from + 1].to_f / 255.0
        seen_blue = pixels[from + 2].to_f / 255.0
        seen_red *= seen_red * 0.8
        seen_green *= seen_green * 0.8
        seen_blue *= seen_blue * 0.8
      end
      light_red = sun.red * lit * sun.z + sun.sky_red
      light_green = sun.green * lit * sun.z + sun.sky_green
      light_blue = sun.blue * lit * sun.z + sun.sky_blue
      # The way to the sun, on the waves.
      level_off = (1.0 - down * down).sqrt
      spark = _high((go_x / long * level_off + wave_x * 2.4) * sun.x + (go_y / long * level_off + wave_y * 2.4) * sun.y + down * sun.z, 0.0)
      spark *= spark
      spark *= spark
      spark *= spark
      spark *= spark
      spark *= spark
      spark *= spark
      spark *= spark * lit * 0.7
      air = _step(side.to_f * 0.5, side.to_f * 9.0, t)
      pixels[at] = _tone(tones, _mix(_mix(_mix(0.16, 0.004, deep) * light_red, seen_red, mirror) + sun.red * spark + light_red * foam * 0.5, haze_red, air))
      pixels[at + 1] = _tone(tones, _mix(_mix(_mix(0.36, 0.032, deep) * light_green, seen_green, mirror) + sun.green * spark + light_green * foam * 0.5, haze_green, air))
      pixels[at + 2] = _tone(tones, _mix(_mix(_mix(0.34, 0.085, deep) * light_blue, seen_blue, mirror) + sun.blue * spark + light_blue * foam * 0.5, haze_blue, air))
      pixels[at + 3] = 255
    end
  end
end

# The point of the land, or of the sea, that a pixel shows: its two places on the
# square. Above the horizon there is none.
export def find(land: Float32[], side: Int, width: Int, height: Int, turn: Float, up: Float, far: Float, column: Float, row: Float) -> Float[]
  assert(land.length == side * side)
  aside = (column - width.to_f * 0.5) / (width.to_f * LENS)
  falls = (row - height.to_f * LEVEL) / (width.to_f * LENS)
  ahead_x = -Math.cos(turn)
  ahead_y = -Math.sin(turn)
  eye_x = side.to_f * 0.5 - ahead_x * far
  eye_y = side.to_f * 0.5 - ahead_y * far
  t = _high(far - side.to_f * 0.72, 4.0)
  while t < far + side.to_f * 0.72
    x = eye_x + (ahead_x - ahead_y * aside) * t
    y = eye_y + (ahead_y + ahead_x * aside) * t
    if x >= 0.0 and y >= 0.0 and x < side.to_f and y < side.to_f
      return [x, y] if up - falls * t <= _high(land[y.to_i * side + x.to_i].to_f, 0.0) * RISE
    end
    t += 0.7
  end
  []
end
