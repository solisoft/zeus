# A temple of marble that no file describes, as the page of demos shows it, on
# the graphics card: zeus build examples/temple.zs --wasm
#
# `_far` says how far a point is from the stone. A ray of light goes from the eye
# by that distance, again and again, until it touches. One more ray goes from
# there to the sun, to know if something is in between.
struct Point
  x: Float32
  y: Float32
  z: Float32
end

# The columns stand 1 apart, 6 in front and 11 on the sides.
const FRONT = 2.5
const SIDE = 5
const FLOOR = 0.45
const HEIGHT = 3.1

def _along(from: Point, ray: Point, t: Float32) -> Point
  Point.new(x: from.x + ray.x * t, y: from.y + ray.y * t, z: from.z + ray.z * t)
end

def _unit(p: Point) -> Point
  size = (p.x * p.x + p.y * p.y + p.z * p.z).sqrt
  Point.new(x: p.x / size, y: p.y / size, z: p.z / size)
end

def _dot(a: Point, b: Point) -> Float32
  a.x * b.x + a.y * b.y + a.z * b.z
end

# How far a point is from a box around the middle: `x`, `y`, `z` are half of its
# sides. It is less than 0 inside.
def _box(px: Float32, py: Float32, pz: Float32, x: Float32, y: Float32, z: Float32) -> Float32
  dx = px.abs - x
  dy = py.abs - y
  dz = pz.abs - z
  ox = [dx, 0].max
  oy = [dy, 0].max
  oz = [dz, 0].max
  (ox * ox + oy * oy + oz * oz).sqrt + [[dx, [dy, dz].max].max, 0].min
end

# A column at `x`, `z` from its middle and `y` above the floor.
def _column(x: Float32, y: Float32, z: Float32) -> Float32
  around = (x * x + z * z).sqrt
  up = (y / HEIGHT).clamp(0, 1)
  # It is thinner above, and swells a little on the way.
  wide = 0.33 - 0.07 * up + 0.02 * up * (1 - up)
  far = around - wide
  if far < 0.08 and y < HEIGHT - 0.3
    # Twenty flutes.
    turn = Math.atan2(z, x) * 20 / 6.2831853
    part = (turn - turn.floor - 0.5).abs
    far += 0.03 * (1 - part * part * 4)
  end
  shaft = [far * 0.8, (y - HEIGHT / 2).abs - HEIGHT / 2].max
  # The capital: a cushion, and a slab on it.
  cushion = [around - 0.3 - (y - HEIGHT + 0.28) * 0.55, (y - HEIGHT + 0.19).abs - 0.09].max * 0.8
  slab = _box(x, y - HEIGHT + 0.05, z, 0.39, 0.05, 0.39)
  [[shaft, cushion].min, slab].min
end

def _far(p: Point) -> Float32
  ax = p.x.abs
  az = p.z.abs
  y = p.y - FLOOR
  # Three steps.
  far = _box(p.x, p.y - 0.075, p.z, 3.5, 0.075, 6)
  far = [far, _box(p.x, p.y - 0.225, p.z, 3.25, 0.075, 5.75)].min
  far = [far, _box(p.x, p.y - 0.375, p.z, 3, 0.075, 5.5)].min
  # The room inside, with a door.
  room = _box(p.x, y - HEIGHT / 2, p.z, 1.55, HEIGHT / 2, 3.7)
  door = _box(p.x, y - 1.1, az - 3.7, 0.5, 1.1, 0.5)
  far = [far, [room, -door].max].min
  # The nearest column, on a side or in front.
  z = p.z - p.z.round.clamp(-SIDE, SIDE)
  x = p.x - ((p.x - 0.5).round.to_f32 + 0.5).clamp(-FRONT, FRONT)
  far = [far, _column(ax - FRONT, y, z)].min
  far = [far, _column(x, y, az - SIDE)].min
  # What the columns carry, with a band of blocks.
  up = y - HEIGHT
  far = [far, _box(p.x, up - 0.2, p.z, 2.86, 0.2, 5.36)].min
  far = [far, _box(p.x, up - 0.6, p.z, 2.82, 0.2, 5.32)].min
  bx = p.x - (p.x * 2).round / 2
  bz = p.z - (p.z * 2).round / 2
  far = [far, _box(bx, up - 0.6, az - 5.32, 0.13, 0.17, 0.05)].min if ax < 2.9
  far = [far, _box(ax - 2.82, up - 0.6, bz, 0.05, 0.17, 0.13)].min if az < 5.4
  far = [far, _box(p.x, up - 0.86, p.z, 3.1, 0.06, 5.6)].min
  # The roof, and the triangle in front of it, which is hollow.
  slope = (up - 0.92) * 0.94 + ax * 0.34 - 1.05
  roof = [[slope, 0.92 - up].max, az - 5.6].max
  hollow = [[slope + 0.16, 1.02 - up].max, 5.42 - az].max
  [far, [roof, -hollow].max].min
end

# Where a ray comes into the box around the temple, and where it leaves it. It
# leaves before it comes when it misses.
struct Way
  from: Float32
  to: Float32
end

def _between(w: Way, from: Float32, ray: Float32, low: Float32, high: Float32) -> Way
  ray = 0.00001 if ray.abs < 0.00001
  by = 1 / ray
  a = (low - from) * by
  b = (high - from) * by
  Way.new(from: [w.from, [a, b].min].max, to: [w.to, [a, b].max].min)
end

def _way(from: Point, ray: Point) -> Way
  w = _between(Way.new(from: 0, to: 60), from.x, ray.x, -3.52, 3.52)
  w = _between(w, from.y, ray.y, 0, 5.65)
  _between(w, from.z, ray.z, -6.02, 6.02)
end

# How far a ray goes before it touches the temple, or -1.
def _touches(from: Point, ray: Point) -> Float32
  w = _way(from, ray)
  t = w.from
  step = 0
  while t < w.to and step < 90
    far = _far(_along(from, ray, t))
    return t if far < 0.0004 * t

    t += far * 0.9
    step += 1
  end
  -1
end

# How much of the sun a point sees: a ray that passes close to the stone loses a
# part of it.
def _sunlight(from: Point, sun: Point) -> Float32
  w = _way(from, sun)
  t = [w.from, 0.03].max
  let seen: Float32 = 1
  step = 0
  while t < w.to and step < 48
    far = _far(_along(from, sun, t))
    return 0 if far < 0.0008

    seen = [seen, far * 26 / t].min
    t += far.clamp(0.02, 0.6)
    step += 1
  end
  seen * seen * (3 - 2 * seen)
end

# The way out of the stone.
def _out(p: Point) -> Point
  let e: Float32 = 0.0012
  a = _far(p.with(x: p.x + e, y: p.y - e, z: p.z - e))
  b = _far(p.with(x: p.x - e, y: p.y - e, z: p.z + e))
  c = _far(p.with(x: p.x - e, y: p.y + e, z: p.z - e))
  d = _far(p.with(x: p.x + e, y: p.y + e, z: p.z + e))
  _unit(Point.new(x: a - b - c + d, y: c - a - b + d, z: b - a - c + d))
end

# How open the place is around a point: a corner gets less light from the sky.
def _open(p: Point, out: Point) -> Float32
  let hidden: Float32 = 0
  let part: Float32 = 1
  for i in 1..4
    away = i.to_f32 * 0.11
    hidden += (away - [_far(_along(p, out, away)), 0].max) * part
    part *= 0.7
  end
  (1 - hidden * 1.5).clamp(0, 1)
end

def _mix(a: Point, b: Point, part: Float32) -> Point
  _along(a, Point.new(x: b.x - a.x, y: b.y - a.y, z: b.z - a.z), part)
end

# The colours are points too: red, green and blue. The sky is that of the
# evening when the sun is `low`, 0 to 1, and hills stand in front of it.
def _sky(ray: Point, sun: Point, low: Float32) -> Point
  up = [ray.y, 0].max
  line = _mix(Point.new(x: 0.70, y: 0.80, z: 0.90), Point.new(x: 0.98, y: 0.60, z: 0.34), low)
  top = _mix(Point.new(x: 0.13, y: 0.31, z: 0.64), Point.new(x: 0.15, y: 0.18, z: 0.42), low)
  colour = _mix(line, top, (up * 1.5).sqrt.clamp(0, 1))
  near = [_dot(ray, sun), 0].max
  glow = near.pow(6) * 0.2 + near.pow(60) * 0.35 + near.pow(2200) * 10
  colour = Point.new(
    x: colour.x + glow,
    y: colour.y + glow * (0.86 - 0.3 * low),
    z: colour.z + glow * (0.6 - 0.4 * low)
  )
  return colour if ray.y > 0.12

  turn = Math.atan2(ray.x, ray.z)
  for i in 0...2
    far = 1 - i.to_f32
    top_of = 0.022 + far * 0.03 + Math.sin(turn * (3 + i) + i * 2) * 0.017 + Math.sin(turn * 11 + i * 4) * 0.006
    if ray.y < top_of + Math.sin(turn * 37 + i) * 0.0022
      hill = _mix(Point.new(x: 0.20, y: 0.27, z: 0.36), Point.new(x: 0.30, y: 0.20, z: 0.27), low)
      colour = _mix(hill, line, 0.28 + far * 0.24)
    end
  end
  colour
end

def _ground(p: Point) -> Point
  # Dry earth and dry grass.
  a = Math.sin(p.x * 0.9 + Math.sin(p.z * 0.7) * 1.7) * Math.sin(p.z * 1.1 + Math.sin(p.x * 0.8) * 1.5)
  b = Math.sin(p.x * 7.3 + Math.sin(p.z * 5.1) * 2) * Math.sin(p.z * 6.7 + Math.sin(p.x * 8.3) * 2)
  _mix(Point.new(x: 0.30, y: 0.24, z: 0.15), Point.new(x: 0.25, y: 0.25, z: 0.13), (0.5 + a * 0.4 + b * 0.25).clamp(0, 1))
end

def _marble(p: Point) -> Point
  vein = Math.sin(p.x * 5.1 + p.y * 2.7 + Math.sin(p.y * 3.7 + p.z * 2.3 + Math.sin(p.x * 9)) * 2.2).abs
  _mix(Point.new(x: 0.70, y: 0.65, z: 0.60), Point.new(x: 0.83, y: 0.78, z: 0.70), (vein * 4).clamp(0, 1))
end

# What a ray of the eye sees.
def _seen(eye: Point, ray: Point, sun: Point, low: Float32) -> Point
  sky = _sky(ray, sun, low)
  t = _touches(eye, ray)
  stone = t > 0
  t = -eye.y / ray.y if not stone and ray.y < -0.0001
  return sky if t <= 0

  p = _along(eye, ray, t)
  out = Point.new(x: 0, y: 1, z: 0)
  own = Point.new(x: 0, y: 0, z: 0)
  if stone
    out = _out(p)
    own = _marble(p)
  else
    own = _ground(p)
  end
  p = _along(p, out, 0.004)
  # The sun, the sky above, and the light that comes back from the ground.
  let direct: Float32 = [_dot(out, sun), 0].max
  direct *= _sunlight(p, sun) if direct > 0
  open = _open(p, out)
  above = (0.55 + 0.45 * out.y) * open * 0.5
  below = (0.5 - 0.5 * out.y) * open * (0.1 + sun.y) * 0.4
  warm = _mix(Point.new(x: 2.05, y: 1.85, z: 1.56), Point.new(x: 2.5, y: 1.25, z: 0.55), low)
  lit = Point.new(
    x: own.x * (warm.x * direct + 0.62 * above + 0.9 * below),
    y: own.y * (warm.y * direct + 0.74 * above + 0.72 * below),
    z: own.z * (warm.z * direct + 1.0 * above + 0.46 * below)
  )
  # The ground goes into the haze.
  _mix(lit, sky, 1 - Math.exp(-[t - 13, 0].max * 0.022))
end

def _byte(x: Float32) -> Int
  # More contrast, then the curve of a screen.
  x = x * (x * 2.51 + 0.03) / (x * (x * 2.43 + 0.59) + 0.14)
  (x.clamp(0, 1).pow(1 / 2.2) * 255).round
end

# How far two pixels are from each other.
def _apart(a: Int, b: Int) -> Int
  red = ((a >> 16) - (b >> 16)).abs
  green = ((a >> 8 & 255) - (b >> 8 & 255)).abs
  [red, [green, ((a & 255) - (b & 255)).abs].max].max
end

struct Eye
  at: Point
  ahead: Point
  right: Point
  up: Point
  width: Int
  height: Int
end

def _looks(eye: Eye, column: Float32, row: Float32) -> Point
  x = (column * 2 - eye.width) / eye.height
  y = 1 - row * 2 / eye.height
  middle = Point.new(x: eye.ahead.x * 1.9, y: eye.ahead.y * 1.9, z: eye.ahead.z * 1.9)
  _unit(_along(_along(middle, eye.right, x), eye.up, y))
end

# `angle` is where the eye stands around the temple. The sun is a direction.
export def draw(pixels: Byte[], width: Int, angle: Float32, sun_x: Float32, sun_y: Float32, sun_z: Float32)
  assert(width > 0)
  height = pixels.length / 4 / width
  assert(height * width * 4 == pixels.length)
  sun = _unit(Point.new(x: sun_x, y: [sun_y, 0.02].max, z: sun_z))
  low = (1 - sun.y * 2.4).clamp(0, 1)
  at = Point.new(x: Math.sin(angle) * 12.6, y: 1.05, z: Math.cos(angle) * 12.6)
  ahead = _unit(Point.new(x: -at.x, y: 2.85 - at.y, z: -at.z))
  right = _unit(Point.new(x: -ahead.z, y: 0, z: ahead.x))
  up = Point.new(x: -right.z * ahead.y, y: right.z * ahead.x - right.x * ahead.z, z: right.x * ahead.y)
  eye = Eye.new(at: at, ahead: ahead, right: right, up: up, width: width, height: height)

  # A ray for each pixel, whose colours stay on the card for the second loop.
  let first: Int32[] = Array.new(width * height, 0)
  gpu for row in 0...height
    for column in 0...width
      c = _seen(eye.at, _looks(eye, column.to_f32 + 0.5, row.to_f32 + 0.5), sun, low)
      first[row * width + column] = (_byte(c.x) << 16 | _byte(c.y) << 8 | _byte(c.z)).to_i32
    end
  end
  # Three more where the neighbours are not alike, for edges without steps.
  gpu for row in 0...height
    for column in 0...width
      i = row * width + column
      here = first[i].to_i
      red = here >> 16
      green = here >> 8 & 255
      blue = here & 255
      other = _apart(here, first[row * width + [column - 1, 0].max].to_i)
      other = [other, _apart(here, first[row * width + [column + 1, width - 1].min].to_i)].max
      other = [other, _apart(here, first[[row - 1, 0].max * width + column].to_i)].max
      other = [other, _apart(here, first[[row + 1, height - 1].min * width + column].to_i)].max
      if other > 20
        for k in 0...3
          x = column.to_f32 + 0.17 + k.to_f32 * 0.33
          y = row.to_f32 + 0.17 + ((k * 2 + 1) % 3).to_f32 * 0.33
          c = _seen(eye.at, _looks(eye, x, y), sun, low)
          red += _byte(c.x)
          green += _byte(c.y)
          blue += _byte(c.z)
        end
        red = (red + 2) / 4
        green = (green + 2) / 4
        blue = (blue + 2) / 4
      end
      pixels[i * 4] = red.to_byte
      pixels[i * 4 + 1] = green.to_byte
      pixels[i * 4 + 2] = blue.to_byte
      pixels[i * 4 + 3] = 255
    end
  end
end

# The same sun and eye for every comparison.
export def sample() -> Byte[]
  let pixels: Byte[] = Array.new(90 * 60 * 4, 0)
  draw(pixels, 90, 0.6, 0.8, 0.45, 0.3)
  pixels
end
