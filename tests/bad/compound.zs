let b: Byte = 200
b += 100  #! E0202 `b = (b + 100).to_byte`
b *= 2 + 3  #! E0202 `b = (b * (2 + 3)).to_byte`
let c: Byte = (1 << 3)  #! E0202 `(1 << 3).to_byte`
let t: String = 1 == 1  #! E0202 `(1 == 1).to_s`
