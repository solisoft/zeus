# fails: 7 bytes do not make a whole count of numbers of 4 bytes at 3:7
let b: Byte[] = Array.new(12, 1)
print(Float32.from_bytes(b.slice(0, 7)))
