# Loops on several cores in a library.
def _rounds(i: Int) -> Int
  k = i
  for j in 0...400
    k = (k * 31 + j) % 1000003
  end
  k
end

export def rounds(n: Int) -> Int[]
  out = Array.new(n, 0)
  parallel for i in 0...n
    text = "#{i}"
    out[i] = _rounds(i) + text.length - text.length
  end
  out
end

export def divide(xs: Int[], by: Int[])
  parallel for i in 0...xs.length
    xs[i] = _rounds(xs[i]) / by[i]
  end
end

export def shift(xs: Float[], out: Float[])
  parallel for i in 1...xs.length
    out[i] = xs[i - 1]
  end
end
