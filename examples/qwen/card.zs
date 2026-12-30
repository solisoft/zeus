# The steps of the model for a graphics card, which reads many pieces of text at
# a time. The numbers stay there from the first loop to the last one: only the
# pieces go there, and what the model makes of the last one comes back.
#
# No loop here can fail once it has started, so the card gets them one after the
# other, and the program only waits for the last one.

# What brings the mean square of each row of `x` to 1.
def scales_of(out: Float32[], x: Float32[], width: Int, small: Float32, count: Int)
  gpu for t in 0...count
    let sum: Float32 = 0
    for i in 0...width
      sum += x[t * width + i] * x[t * width + i]
    end
    out[t] = 1 / (sum / width + small).sqrt
  end
end

# Each row of `x` made level, with as much of each number as `by` says, in 8 bits:
# each block of 32 numbers has its own step.
def shrink_level(
  near: Int8[],
  steps: Float32[],
  x: Float32[],
  scales: Float32[],
  by: Float32[],
  blocks: Int,
  count: Int
)
  gpu for t in 0...count
    for b in 0...blocks
      let most: Float32 = 0
      for i in 0...32
        most = [most, (x[(t * blocks + b) * 32 + i] * by[b * 32 + i]).abs].max
      end
      let to: Float32 = 0
      to = 127 / most if most > 0
      for i in 0...32
        y = x[(t * blocks + b) * 32 + i] * by[b * 32 + i] * to
        near[(t * blocks + b) * 32 + i] = [127, [-127, y].max].min.round.to_i8
      end
      steps[t * blocks + b] = most * scales[t] / 127
    end
  end
end

# The same for numbers as they are.
def shrink(near: Int8[], steps: Float32[], x: Float32[], count: Int)
  gpu for b in 0...count
    let most: Float32 = 0
    for i in 0...32
      most = [most, x[b * 32 + i].abs].max
    end
    let to: Float32 = 0
    to = 127 / most if most > 0
    for i in 0...32
      near[b * 32 + i] = [127, [-127, x[b * 32 + i] * to].max].min.round.to_i8
    end
    steps[b] = most / 127
  end
end

# And for as much of `x` as the gate lets through.
def shrink_gated(near: Int8[], steps: Float32[], x: Float32[], gate: Float32[], count: Int)
  gpu for b in 0...count
    let most: Float32 = 0
    for i in 0...32
      most = [most, gated(x[b * 32 + i], gate[b * 32 + i]).abs].max
    end
    let to: Float32 = 0
    to = 127 / most if most > 0
    for i in 0...32
      y = gated(x[b * 32 + i], gate[b * 32 + i]) * to
      near[b * 32 + i] = [127, [-127, y].max].min.round.to_i8
    end
    steps[b] = most / 127
  end
end

def gated(x: Float32, gate: Float32) -> Float32
  x * gate / (1 + Math.exp([80, -gate].min))
end

# A table of weights times each row of `near`: `blocks` blocks of 32 numbers. The
# answers go after `start` other rows, or are added to what is there.
def multiply(
  out: Float32[],
  small: Int8[],
  scales: Float32[],
  near: Int8[],
  steps: Float32[],
  rows: Int,
  blocks: Int,
  start: Int,
  count: Int
)
  first = start * rows
  gpu for row in 0...rows
    for t in 0...count
      let sum: Float32 = 0
      for b in 0...blocks
        at = (row * blocks + b) * 32
        from = (t * blocks + b) * 32
        part = 0
        for i in 0...32
          part += small[at + i] * near[from + i]
        end
        sum += part.to_f32 * scales[row * blocks + b] * steps[t * blocks + b]
      end
      out[first + t * rows + row] = sum
    end
  end
end

def add(x: Float32[], y: Float32[], count: Int)
  gpu for i in 0...count
    x[i] += y[i]
  end
end

# Each head, made level, then turned by the place of its piece. The answers go
# after those of `start` other pieces.
def turn(
  out: Float32[],
  x: Float32[],
  by: Float32[],
  small: Float32,
  across: Float32[],
  along: Float32[],
  half: Int,
  seen: Int,
  start: Int,
  heads: Int,
  count: Int
)
  gpu for t in 0...count
    for h in 0...heads
      at = (t * heads + h) * 2 * half
      to = ((start + t) * heads + h) * 2 * half
      let sum: Float32 = 0
      for i in 0...2 * half
        sum += x[at + i] * x[at + i]
      end
      scale = 1 / (sum / (2 * half).to_f32 + small).sqrt
      for s in 0...2
        for i in 0...half
          a = x[at + i] * scale * by[i]
          b = x[at + half + i] * scale * by[half + i]
          c = across[(seen + t) * half + i]
          d = along[(seen + t) * half + i]
          turned = a * c - b * d
          turned = a * d + b * c if s == 1
          out[to + s * half + i] = turned
        end
      end
    end
  end
end

# How well what one head asks goes with the answer of each piece so far. Each row
# of `rows` is a piece.
def match_all(
  rows: Float32[],
  asked: Float32[],
  answered: Float32[],
  head: Int,
  heads: Int,
  group: Int,
  groups: Int,
  part: Int,
  past: Int,
  count: Int
)
  scale = 1 / part.to_f32.sqrt
  first = head * count * past
  gpu for t in 0...count
    for u in 0...past
      let sum: Float32 = 0
      for i in 0...part
        sum += asked[(t * heads + head) * part + i] * answered[(u * groups + group) * part + i]
      end
      rows[first + t * past + u] = sum * scale
    end
  end
end

# From scores to parts that add up to 1. A piece only sees those up to itself.
def chances(out: Float32[], rows: Float32[], past: Int, seen: Int, heads: Int, count: Int)
  gpu for h in 0...heads
    for t in 0...count
      at = (h * count + t) * past
      let best: Float32 = -1000000
      for u in 0...past
        x = rows[at + u]
        best = [best, x].max if u <= seen + t
      end
      let sum: Float32 = 0
      for u in 0...past
        x = rows[at + u]
        sum += Math.exp(x - best) if u <= seen + t
      end
      by = 1 / sum
      for u in 0...past
        x = rows[at + u]
        let one: Float32 = 0
        one = Math.exp(x - best) * by if u <= seen + t
        out[at + u] = one
      end
    end
  end
end

# What one head takes from the pieces that it sees.
def take_all(
  taken: Float32[],
  rows: Float32[],
  carried: Float32[],
  head: Int,
  heads: Int,
  group: Int,
  groups: Int,
  part: Int,
  past: Int,
  count: Int
)
  first = head * part
  from = head * count * past
  gpu for t in 0...count
    for i in 0...part
      let sum: Float32 = 0
      for u in 0...past
        sum += rows[from + t * past + u] * carried[(u * groups + group) * part + i]
      end
      taken[first + t * heads * part + i] = sum
    end
  end
end
