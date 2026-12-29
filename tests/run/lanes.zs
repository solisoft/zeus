# Vectors: as values, in structs, arrays and hashes, and from the elements of an
# array and back.
struct Pair
  a: Float32x8
  flag: Bool
  b: Floatx4
end

struct Box<T>
  items: T[]
end

def fused(a: Float32x8, b: Float32x8, more: Float32) -> Float32x8
  a * b + more
end

def distance(xs: Float32[], ys: Float32[]) -> Float
  assert(xs.length == ys.length)
  sum = Float32x8.new(0)
  i = 0
  while i + 8 <= xs.length
    gap = xs.load(i) - ys.load(i)
    sum += gap * gap
    i += 8
  end
  total = sum.sum
  while i < xs.length
    gap = xs[i] - ys[i]
    total += (gap * gap).to_f
    i += 1
  end
  total.sqrt
end

def find(xs: Floatx4[], x: Float) -> Floatx4?
  for v in xs
    return v if v[0] == x
  end
  nil
end

v = Float32x8.new(1, 2, 3, 4, 5, 6, 7, 8)
w = Float32x8.new(0.5)
print(v, w, v + w, v * 2, 1 - v, v / w, -v)
print(v.sum, v.min, v.max, [v, 4].min, [w, v, 3.5].max, (-v).abs, v.sqrt[3], v[0], v[-1], v.to_a.sum)
print(v == v, v == w, v != w, "#{w}")
d = Floatx4.new(1.5, -2, 1e10, 0)
print(d.sum, d * d, d.min, d.max, [d, 0].max, d.abs.sqrt)
p = Pair.new(a: v, flag: true, b: d)
print(p, p.a[2], p.with(flag: false).b, p == p)
p.a = p.a + 1
p.a += p.a
print(p.a)
vs = [d, d + 1, d * 2]
vs[1] = vs[0] * vs[2]
vs.push(Floatx4.new(9))
print(vs, vs.length, vs.map { |x| x.sum }, vs == vs, find(vs, 9) ?? d, find(vs, 7) == nil)
print(Box.new(items: [v, w]).items[1].sum, fused(v, w, 0.25))
let xs: Float32[] = Array.new(20, 0)
for i in 0...20
  xs[i] = i.to_f32
end
ys = xs.map { |x| x * 0.5 }
print(distance(xs, ys), distance(xs, xs))
xs.store(3, v)
xs.store(12, xs.load(3) * xs.load(0))
print(xs)
let h: Hash<String, Float32x8> = {"a": v}
h["b"] = h["a"] * 2
print(h, h.get("c") == nil)

none = 0.0 / 0.0
odd = Floatx4.new(2, none, -1, 5)
print(odd.min, odd.max, odd == odd, [odd, 3].min, [Floatx4.new(3), odd].max, 1 / Floatx4.new(0.0, 1, 2, 4))
