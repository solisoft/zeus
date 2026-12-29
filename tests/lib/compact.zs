# Whole numbers of 8, 16 and 32 bits, on both sides of a call.
export def add(a: Int8, b: Int16, c: Int32) -> Int
  a * 1000000 + b * 1000 + c
end

export def low(n: Int) -> Int8
  n.to_i8
end

export def middle(n: Int) -> Int16
  n.to_i16
end

export def high(n: Int) -> Int32
  n.to_i32
end

export def score(weights: Int8[], xs: Int8[]) -> Int
  weights.dot(xs)
end

export def move(xs: Int16[], by: Int16)
  for i in 0...xs.length
    xs[i] = (xs[i] + by).to_i16
  end
end

export def places(n: Int) -> Int32[]
  let out: Int32[] = Array.new(n, 0)
  for i in 0...n
    out[i] = (i * -100000).to_i32
  end
  out
end

export def quantized(xs: Float32[], scale: Float32) -> Int8[]
  xs.map { |x| (x * scale).round.clamp(-127, 127).to_i8 }
end
