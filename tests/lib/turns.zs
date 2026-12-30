# What can go wrong in the turns of a parallel loop, in a library.
struct Four
  a: Float
  b: Float
  c: Float
  d: Float
end

def _down(n: Int, x: Four) -> Float
  xs = [x.a, x.b, x.c, x.d]
  return xs[-n % 4] if n < 0

  _down(n + 1, Four.new(a: x.b, b: x.c, c: x.d, d: xs[0] + 1.0)) + xs[1]
end

# Every turn from `from` on calls itself without end.
export def deep(n: Int, from: Int) -> Float
  out = Array.new(n, 0.0)
  parallel for i in 0...n
    out[i] = i.to_f
    out[i] = _down(1, Four.new(a: 1.0, b: 2.0, c: 3.0, d: 4.0)) if i >= from
  end
  out.sum
end

# The turns in `places` fail: the first one in order is the one that counts.
export def first(n: Int, places: Int[]) -> Int
  out = Array.new(n, 0)
  parallel for i in 0...n
    for k in 0...200
      out[i] += (i * k) % 7
    end
    for p in places
      throw "turn #{i}" if i == p
    end
  end
  out.sum
end

# Memory for each turn, and errors that stay in it.
export def words(n: Int, size: Int) -> Int
  out = Array.new(n, 0)
  parallel for i in 0...n
    let words: String[] = []
    for k in 0...size
      words.push("#{i}:#{k}")
    end
    try
      out[i] = words.join(",").length + words[i % (size + 1)].length
    catch
      out[i] = -1
    end
  end
  out.sum
end
