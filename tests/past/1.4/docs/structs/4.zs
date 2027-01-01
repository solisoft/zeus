struct Particle
  x: Float
  speed: Float

  def energy -> Float
    @speed * @speed / 2.0
  end

  def advance(dt: Float)
    @x += @speed * dt
  end

  def bounce(wall: Float) -> Bool
    return false if @x < wall

    @speed = 0.0 - @speed
    true
  end
end

p = Particle.new(x: 0.0, speed: 3.0)
p.advance(2.0)
print(p.x, p.energy, p.bounce(5.0), p.speed)

all = [p, p]
all[1].advance(1.0)
print(all[0].x, all[1].x)
