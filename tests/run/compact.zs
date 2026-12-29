# Numbers that take less room: they are read as an Int or as a Float32.
let a: Int8[] = [1, -2, 127, -128]
let b: Int32[] = Array.new(4, 7)
let c: Int16[] = [300, -300]
let h: Float16[] = [0.1, 1.0, -2.5, 65504, 1e-7, 0.0]
print(a, b, c, h, a.sum, b.sum, h.sum, a.dot(a), b.dot(b), h.dot(h), c.dot(c))
b[0] = (a[1] * 1000).to_i32
b[1] = a[1]
print(b[0] + a[3], b, a.min ?? 0, a.sort, h.sort, a.includes?(127), a.index_of(-128), a.join("/"), a == [1, -2, 127, -128])
let x: Float16 = 0.1
y = 0.1.to_f16
print(x == y, x, y * 2.0, x + 1, -x, x.sqrt, x.to_f, Math.sin(x), 3.to_f16, x.round(2))
let i: Int8 = 5
print(i.pow(2), i.even?, -i, i.to_s(2), i.clamp(0, 3), i.to_f, [i, a[1]].max, i * 1.5, "#{i}", i.inspect, "ab" * i)
n = 300
print(n.to_byte, (n - 200).to_i8, n.to_i16, n.to_i32)
let z: Int32 = i
let w: Float = i
print(z, w, [i, z], [x, 1.5], [i, 1000].max)
h[1] = (h[0] + 0.25).to_f16
print(h)

struct P
  a: Int8
  b: Float16
  c: Int32
  d: Int16?
end

p = P.new(1, 0.5, 7, nil)
print(p, p == P.new(1, 0.5, 7, nil), p.with(d: 4), P.new(-1, 1.5, -7, -4).d ?? 0)
parallel for k in 0...a.length
  a[k] = (a[k] / 2).to_i8
end
print(a, a.map { |x| x * 2 }, h.map { |x| x * 2.0 }, a.sort_by { |x| -x }, a.reverse, a.slice(1, 3), a.filter { |x| x > 0 })
a.push(9)
swap(a, 0, 4)
print(a)

# Conversions on the way, and the nearest value when there are two.
struct Small
  first: Int16
  second: Float16
end

def twice(x: Int) -> Int
  x * 2
end

def half_of(x: Float) -> Float16
  (x / 2).to_f16
end

s = Small.new(first: a[1], second: 1.0 / 3.0)
print(s, twice(a[1]), half_of(s.second), s.first == a[1], s.second > 0.3333)
let from_byte: Int16 = 200.to_byte
let one: Int32[] = [from_byte, a[0], -7]
print(from_byte, one, one.max ?? 0, 65519.0.to_f16, 65520.0.to_f16, 1.00048828125.to_f16, 1.0014648437500002.to_f16)
print((-0.4).round, 0.49999999999999994.round, 2.5.round, (-2.5).round, (-0.5).floor, (-0.5).ceil, 1e300.floor, 7.0.ceil)
let counts: Hash<String, Int8> = {"a": 1}
counts["b"] = 2.to_i8
print(counts, counts["b"] + 1000, (counts.get("z") ?? 5) * 3)
match a[2]
  63 => print("63")
  _ => print("another")
end
total = 0
for x in one
  total += x
end
print(total, a.reduce(fn(sum, x) sum + x, 0), a.to_s, h.min ?? 0.0, one.first ?? 0)

# The exact sum, where the products of 32 bits need 64.
let long: Int32[] = Array.new(1000, 2147483647)
let signs: Int32[] = Array.new(1000, 0)
for i in 0...1000
  signs[i] = 1000000000
  signs[i] = -1000000000 if i.odd?
end
print(long.dot(signs), long.sum, signs.sum)
let bytes: Byte[] = Array.new(100000, 255)
print(bytes.dot(bytes))

# The compiler computes these, so it knows that they fit.
const STEP = 5
let small: Int8 = 100 + 20
let flags: Byte = STEP << 4 | 1
let places: Int16[] = [1, -2 * STEP, 0x7fff]
let half: Float32 = 7 / 2
print(small, flags, places, half)
