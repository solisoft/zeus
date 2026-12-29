# `exp`, `log` and `tanh` on Float32: the same digits on every machine, one by
# one and in a vector.
let xs: Float32[] = [0.0, 1.0, -1.0, 0.5, -0.25, 0.001, 3.3, -7.7, 20.5, 88.7, 88.8, -87.5, -100.0, -200.0, 9.0, -0.0]
xs.push(Math.exp(xs[9]) * 100.0)
xs.push(xs[16] - xs[16])
print(xs[16], xs[17].nan?)
exps = xs.map { |x| Math.exp(x) }
tanhs = xs.map { |x| Math.tanh(x) }
logs = xs.map { |x| Math.log(x) }
print(exps)
print(tanhs)
print(logs)

def same(a: Float32[], v: Float32x8, at: Int) -> Bool
  for i in 0...8
    x = a[at + i]
    return false unless x == v[i] or (x.nan? and v[i].nan?)
  end
  true
end

for at in [0, 8, 10]
  v = xs.load(at)
  print(same(exps, Math.exp(v), at), same(tanhs, Math.tanh(v), at), same(logs, Math.log(v), at))
end
let whole: Float32 = 2.0
print(Math.exp(whole), Math.exp(2.0), Math.log(Math.exp(whole)), Math.exp(Float32x8.new(whole)).sum)
let tiny: Float32 = 0.000000000000000000000000000000000000000001
print(Math.log(tiny), Math.tanh(tiny) == tiny, Math.exp(tiny))
