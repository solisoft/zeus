# What the model does when a character looks at those before it. A head has
# `PART` of the `WIDTH` numbers of a row.
import "model.zs"

# How well `asked`, from `at` on, goes with each of the first `count` answers.
# `keys` has the answers as columns, `SEEN` in a row, so that 64 of them are
# computed at once.
def scores(row: Float32[], asked: Float32[], at: Int, keys: Float32[], head: Int, count: Int)
  scale = (1.0 / PART.to_f.sqrt).to_f32
  for block in 0...(count + 63) / 64
    s0 = Float32x8.new(0)
    s1 = s0
    s2 = s0
    s3 = s0
    s4 = s0
    s5 = s0
    s6 = s0
    s7 = s0
    for r in 0...PART
      x = asked[at + r]
      j = (head * PART + r) * SEEN + block * 64
      s0 += keys.load(j) * x
      s1 += keys.load(j + 8) * x
      s2 += keys.load(j + 16) * x
      s3 += keys.load(j + 24) * x
      s4 += keys.load(j + 32) * x
      s5 += keys.load(j + 40) * x
      s6 += keys.load(j + 48) * x
      s7 += keys.load(j + 56) * x
    end
    j = block * 64
    row.store(j, s0 * scale)
    row.store(j + 8, s1 * scale)
    row.store(j + 16, s2 * scale)
    row.store(j + 24, s3 * scale)
    row.store(j + 32, s4 * scale)
    row.store(j + 40, s5 * scale)
    row.store(j + 48, s6 * scale)
    row.store(j + 56, s7 * scale)
  end
end

# Makes chances of the first `count` scores: they add up to 1. The others get 0.
def chances_of(row: Float32[], count: Int)
  best = row.slice(0, count).max ?? 0
  for i in count...row.length
    row[i] = 0
  end
  for i in 0...count
    row[i] = Math.exp(row[i] - best)
  end
  by = (1.0 / row.slice(0, count).sum).to_f32
  for i in 0...count
    row[i] *= by
  end
end

# Adds up `count` rows of `v`, the first at `at`, each as much as its number in
# `by` says: these are at `from`, `from + step`…
def mix(out: Float32[], to: Int, by: Float32[], from: Int, step: Int, v: Float32[], at: Int, count: Int)
  s0 = Float32x8.new(0)
  s1 = s0
  s2 = s0
  s3 = s0
  for u in 0...count
    x = by[from + u * step]
    j = at + u * WIDTH
    s0 += v.load(j) * x
    s1 += v.load(j + 8) * x
    s2 += v.load(j + 16) * x
    s3 += v.load(j + 24) * x
  end
  out.store(to, s0)
  out.store(to + 8, s1)
  out.store(to + 16, s2)
  out.store(to + 24, s3)
end
