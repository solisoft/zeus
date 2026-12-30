export def waves(n: Int, time: Float32) -> Float32[]
  let out: Float32[] = Array.new(n, 0)
  gpu for i in 0...n
    out[i] = Math.sin(i.to_f32 / 10 + time)
  end
  out
end
