v = Float32x8.new(1)
d = Floatx4.new(1, 2, 3, 4)
print(v + d)  #! E0202
print(v % 2)  #! E0202
print(v < 2)  #! E0202
let w: Float32x8 = 3  #! E0202 `Float32x8.new(3)`
x = 0.5
x = x * 2
print(v * x)  #! E0202 `x.to_f32`
print(Floatx4.new(1, 2))  #! E0203
v[0] = 1  #! E0202
print(v.length)  #! E0204
let ks: Int[] = [1, 2, 3, 4]
print(ks.load(0))  #! E0204
let h: Hash<Floatx4, Int> = {}  #! E0202

export def total(v: Floatx4) -> Float  #! E0211
  v.sum
end
