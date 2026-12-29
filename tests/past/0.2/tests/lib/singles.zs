# Numbers of 32 bits, on both sides of a call.
export def scale(xs: Float32[], by: Float32) -> Float
  for i in 0...xs.length
    xs[i] *= by
  end
  xs.sum
end

export def half(x: Float32) -> Float32
  x / 2
end

export def similarity(a: Float32[], b: Float32[]) -> Float
  a.dot(b)
end
