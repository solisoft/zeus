let weights: Float32[] = [0.5, -1.0, 2.0]
File.write("weights.bin", weights.to_bytes)
bytes = File.read("weights.bin").bytes
print(bytes.length, Float32.from_bytes(bytes))
print(Float32.from_bytes(bytes.slice(4, 8)))
