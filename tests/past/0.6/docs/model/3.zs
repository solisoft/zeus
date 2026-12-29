def chances(scores: Float32[]) -> Float32[]
  best = scores.max ?? 0
  out = scores.map { |s| Math.exp(s - best) }
  all = out.sum
  out.map { |p| (p / all).to_f32 }
end

print(chances([1.0, 2.0, 4.0]).map { |p| p.round(3) })
