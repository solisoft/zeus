let pixels: Byte[] = [0, 80, 255, 0, 255, 0]
counts = Array.new(256, 0)
for pixel in pixels
  counts[pixel] += 1
end
print(counts[0], counts[255])
