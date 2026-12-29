let weights: Float32[] = [0.5, 1, 0.1]
weights[0] *= 3
mean = weights.sum / weights.length
print(weights[0], weights[2], mean.to_f32)
