let weights: Float32[] = [0.52, -1.0, 0.031]
let small: Int8[] = weights.map { |w| (w * 127.0).round.clamp(-127, 127).to_i8 }
print(small, small.dot(small), small[0] * 1000)
let half: Float16 = 0.1
print(half, half + 1)
