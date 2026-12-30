let powers: Float32[] = [8, 6]
let heights: Float32[] = [2, 1]
let seen: Float32[] = Array.new(2, 0)
gpu for i in 0...seen.length
  seen[i] = powers[i] / (heights[i] * heights[i])
end
print(seen)
