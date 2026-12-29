# What Soli does not have, and the types of the answers.
const TURN = 2.0 * Math.pi
extern def tanh(x: Float) -> Float
extern def coshf(x: Float32) -> Float32

def same(a: Float, b: Float) -> Bool
  (a - b).abs <= 0.00000000001 * [1.0, a.abs].max
end

def all_near(x: Float) -> Bool
  s = Math.sin(x)
  c = Math.cos(x)
  up = Math.exp(x)
  down = Math.exp(-x)
  same(s * s + c * c, 1.0) and same(Math.tan(x), s / c) and same(Math.sinh(x), (up - down) / 2.0) and
  same(Math.cosh(x), (up + down) / 2.0) and same(Math.tanh(x), (up - down) / (up + down)) and
  same(Math.tanh(x), tanh(x)) and same(Math.log(up), x) and same(Math.log2(up) * Math.log(2), x) and
  same(Math.asin(s / 1.0), Math.atan2(s, c.abs)) and same(Math.acos(c), Math.atan2(s.abs, c)) and
  same(Math.atan(s / c), Math.asin(s) * (c / c.abs)) and same(Math.hypot(s, c), 1.0) and
  same(up.pow(3), Math.exp(3.0 * x)) and same(Math.cbrt(up).pow(3), up)
end

good = 0
for i in -50..50
  good += 1 if all_near(i.to_f * 0.13 + 0.001)
end
print(good, TURN)

# Cube roots are exact when they can be.
exact = 0
for i in -2000..2000
  exact += 1 if Math.cbrt(i * i * i) == i.to_f
end
print(exact, Math.cbrt(0.5.pow(300)) == 0.5.pow(100))

# Powers.
print(1.0.pow(Math.log(-1.0)), (-1.0).pow(1.0 / 0.0), 4.0.pow(0.5), 10.0.pow(3), 2.pow(-1.0), 0.0.pow(0))
sum = 0
for n in 0..62
  sum = sum ^ 2.pow(n) ^ (-1).pow(n) ^ 3.pow(n % 40)
end
three = 3
print(sum, three.pow(2), three.pow(5), three.pow(39), three.pow(0), three.pow(1), (three + 1).pow(3) - 1)

# A Float32 stays one, and a number that is written follows the other.
let x: Float32 = 0.5
let ys: Float32[] = [Math.sin(x).round(4), x.pow(2), x.pow(1.5).round(4), Math.atan2(x, 1.0).round(4), Math.exp(x).round(4)]
print(ys, Math.cbrt(x).round(4), coshf(x).round(4), Math.hypot(x, x.to_f).round(6))
let b: Byte = 9
print(Math.log(b).round(6), b.pow(2), b.odd?, b.gcd(6), b.between?(9, 10))

# The largest numbers.
low = -9223372036854775807 - 1
print(low.gcd(6), 0.gcd(0), 0.lcm(5), 3037000499.pow(2), (3037000499 * 3037000500).lcm(3037000499))

# Numbers at random are all over the place, and two of them are never the same.
let seen: Hash<Int, Int> = {}
total = 0.0
parallel for i in 0...10000
  total += Math.random
end
for i in 0...1000
  r = Math.random
  seen[(r * 1000000000000.0).to_i] = i
end
print(total.between?(4700, 5300), seen.length > 990)
