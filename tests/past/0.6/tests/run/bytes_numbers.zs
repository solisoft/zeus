# Numbers as the bytes of a file.
let xs: Float32[] = [1.5, -2.0, 0.0]
b = xs.to_bytes
print(b, Float32.from_bytes(b) == xs)
let ks: Int16[] = [1, -2, 300]
print(ks.to_bytes, Int16.from_bytes(ks.to_bytes), Int8.from_bytes(ks.to_bytes), Int32.from_bytes([1, 0, 0, 0, 255, 255, 255, 255]))
print(Int.from_bytes([5, 6].to_bytes), Float.from_bytes([0.1, 1e20].to_bytes), [0.1].to_bytes, Float16.from_bytes([0, 60]))
data = b
print(Float32.from_bytes(data.slice(4, 12)), Float32.from_bytes(data.slice(0, 0)).length)

def small(x: Byte[]) -> Int
  Int32.from_bytes(x.slice(0, 4)).sum
end

print(small([1, 1, 0, 0, 9]))
