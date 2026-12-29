let a: Int8 = 128  #! E0202
let b: Int32[] = [1, 3000000000]  #! E0202
let c: Int16 = 5
let d: Int8 = c  #! E0202 `c.to_i8`
let e: Int32 = c
let f: Float16 = 0.1
f = f * 2  #! E0202 `(f * 2).to_f16`
c += 1  #! E0202 `c = (c + 1).to_i16`
let g: Float16 = c  #! E0202 `c.to_f16`
print(a, b, d, e, f, g, 2.5.to_i8)  #! E0204
let h: Hash<Int8, Int> = {}  #! E0202
export def scale(xs: Float16[])  #! E0211
  xs[0] = 0
end
