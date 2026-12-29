# Every kind of array that a function can return.
export def squares(n: Int) -> Int[]
  let out: Int[] = []
  for i in 0...n
    out.push(i * i)
  end
  out
end

export def halves(xs: Float[]) -> Float[]
  out = Array.new(xs.length, 0.0)
  for i in 0...xs.length
    out[i] = xs[i] / 2.0
  end
  out
end

export def singles(xs: Float[]) -> Float32[]
  let out: Float32[] = Array.new(xs.length, 0.0)
  for i in 0...xs.length
    out[i] = xs[i].to_f32
  end
  out
end

export def letters(text: String) -> Byte[]
  text.bytes
end

export def positive(xs: Int[]) -> Bool[]
  out = Array.new(xs.length, false)
  for i in 0...xs.length
    out[i] = xs[i] > 0
  end
  out
end

# The array of the caller comes back as another one.
export def same(xs: Int[]) -> Int[]
  xs[0] = 7 if xs.length > 0
  xs
end
