let few: Int8[] = [1, 2]
let half: Float? = few[1]
let exact: Float32[] = [1, 0.1]
print(half ?? 0.0, exact)
print(300.to_byte, (-1).to_byte, 1e300.to_i, (0.0 / 0.0).to_i, -2.7.to_i)
