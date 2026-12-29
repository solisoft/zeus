let b: Byte = 200
b += 100  #! E0202 `b = (b + 100).to_byte`
b *= 2 + 3  #! E0202 `b = (b * (2 + 3)).to_byte`
n = 3
let c: Byte = (1 << n)  #! E0202 `(1 << n).to_byte`
let d: Byte = 1 << 8  #! E0202
let t: String = 1 == 1  #! E0202 `(1 == 1).to_s`
