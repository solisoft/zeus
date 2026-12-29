export def mean(xs: Float[]) -> Float
  assert(xs.length > 0)
  xs.sum / xs.length
end

export def scale(xs: Float[], by: Float)
  for i in 0...xs.length
    xs[i] = xs[i] * by
  end
end

export def stars(count: Int) -> String
  text = ""
  for i in 0...count
    text = text + "★"
  end
  text
end
