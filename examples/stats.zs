# A library for a host program: zeus build examples/stats.zs --lib

# Mean and standard deviation, written into `out`.
export def summary(xs: Float[], out: Float[]) -> Bool
  return false if xs.length == 0

  total = 0.0
  for x in xs
    total += x
  end
  mean = total / xs.length
  spread = 0.0
  for x in xs
    spread += (x - mean) * (x - mean)
  end
  out[0] = mean
  out[1] = (spread / xs.length).sqrt
  true
end

# How many times each byte value appears.
export def histogram(data: Byte[], counts: Int[])
  for b in data
    counts[b] += 1
  end
end

export def shout(text: String, times: Int) -> String
  bytes = text.bytes
  for i in 0...bytes.length
    c = bytes[i].to_i
    bytes[i] = (c - 32).to_byte if c >= 97 and c <= 122
  end
  word = bytes.to_s
  all = ""
  for i in 0...times
    all = all + word
  end
  all + "!"
end

export def checked_div(a: Int, b: Int) -> Int
  arena
    scratch = Array.new(100000, a)
    return scratch[-1] / b
  end
end

export def flip(b: Bool, low: Byte) -> Byte
  return 255 if b

  low
end
