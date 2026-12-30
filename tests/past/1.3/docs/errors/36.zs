let xs: Float32[] = Array.new(4, 0)
gpu for i in 0...xs.length
  xs[i] = i.to_f32 * 0.5
end
print(xs)
