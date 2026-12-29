struct Body
  x: Float
  y: Float
  z: Float
  vx: Float
  vy: Float
  vz: Float
  mass: Float
end

const PI = 3.141592653589793
const SOLAR_MASS = 4.0 * 3.141592653589793 * 3.141592653589793
const DAYS = 365.24

def bodies() -> Body[]
  m = SOLAR_MASS
  d = DAYS
  [
    Body.new(0.0, 0.0, 0.0, 0.0, 0.0, 0.0, m),
    Body.new(4.84143144246472090, -1.16032004402742839, -0.103622044471123109, 0.00166007664274403694 * d, 0.00769901118419740425 * d, -0.0000690460016972063023 * d, 0.000954791938424326609 * m),
    Body.new(8.34336671824457987, 4.12479856412430479, -0.403523417114321381, -0.00276742510726411831 * d, 0.00499852801234917238 * d, 0.0000230417297573763929 * d, 0.000285885980666130812 * m),
    Body.new(12.8943695621391310, -15.1111514016986312, -0.223307578892655734, 0.00296460137564761618 * d, 0.00237847173959480950 * d, -0.0000296589568540237556 * d, 0.0000436624404335156298 * m),
    Body.new(15.3796971148509165, -25.9193146099879641, 0.179258772950371181, 0.00268067772490389322 * d, 0.00162824170038242295 * d, -0.0000951592254519715870 * d, 0.0000515138902046611451 * m)
  ]
end

def energy(bs: Body[]) -> Float
  e = 0.0
  for i in 0...bs.length
    b = bs[i]
    e += 0.5 * b.mass * (b.vx * b.vx + b.vy * b.vy + b.vz * b.vz)
    for j in i + 1...bs.length
      dx = b.x - bs[j].x
      dy = b.y - bs[j].y
      dz = b.z - bs[j].z
      e -= b.mass * bs[j].mass / (dx * dx + dy * dy + dz * dz).sqrt
    end
  end
  e
end

def offset(bs: Body[])
  px = 0.0
  py = 0.0
  pz = 0.0
  for b in bs
    px += b.vx * b.mass
    py += b.vy * b.mass
    pz += b.vz * b.mass
  end
  bs[0].vx = -px / SOLAR_MASS
  bs[0].vy = -py / SOLAR_MASS
  bs[0].vz = -pz / SOLAR_MASS
end

def advance(bs: Body[], dt: Float)
  for i in 0...bs.length
    for j in i + 1...bs.length
      dx = bs[i].x - bs[j].x
      dy = bs[i].y - bs[j].y
      dz = bs[i].z - bs[j].z
      d2 = dx * dx + dy * dy + dz * dz
      mag = dt / (d2 * d2.sqrt)
      mi = bs[i].mass * mag
      mj = bs[j].mass * mag
      bs[i].vx -= dx * mj
      bs[i].vy -= dy * mj
      bs[i].vz -= dz * mj
      bs[j].vx += dx * mi
      bs[j].vy += dy * mi
      bs[j].vz += dz * mi
    end
  end
  for i in 0...bs.length
    bs[i].x += dt * bs[i].vx
    bs[i].y += dt * bs[i].vy
    bs[i].z += dt * bs[i].vz
  end
end

bs = bodies()
offset(bs)
print(energy(bs))
for i in 0...6000000
  advance(bs, 0.01)
end
print(energy(bs))
