# The steps of the model for one piece alone, on a graphics card. All the weights
# go through it for each piece that the model writes: what counts is how fast the
# card reads its memory, and how few times a loop has to wait for another one.

# A row of a table is cut in parts of `EACH` blocks of 32 numbers, that the card
# reads side by side.
const EACH = 4

# The squares of each block of `x`.
def squares_of(squares: Float32[], x: Float32[], blocks: Int)
  gpu for b in 0...blocks
    let sum: Float32 = 0
    for i in 0...32
      sum += x[b * 32 + i] * x[b * 32 + i]
    end
    squares[b] = sum
  end
end

# As much of each number of `x` as `by` says, in 8 bits. What makes `x` level comes
# later, with the squares: the two loops run side by side.
def shrink_one(near: Int8[], steps: Float32[], x: Float32[], by: Float32[], blocks: Int)
  gpu for b in 0...blocks
    let most: Float32 = 0
    for i in 0...32
      most = [most, (x[b * 32 + i] * by[b * 32 + i]).abs].max
    end
    let to: Float32 = 0
    to = 127 / most if most > 0
    for i in 0...32
      y = x[b * 32 + i] * by[b * 32 + i] * to
      near[b * 32 + i] = [127, [-127, y].max].min.round.to_i8
    end
    steps[b] = most / 127
  end
end

# `x` made level, with as much of each number as `by` says.
def level_one(out: Float32[], x: Float32[], squares: Float32[], by: Float32[], small: Float32, blocks: Int)
  gpu for b in 0...blocks
    let sum: Float32 = 0
    for i in 0...blocks
      sum += squares[i]
    end
    scale = 1 / (sum / (blocks * 32).to_f32 + small).sqrt
    for i in 0...32
      out[b * 32 + i] = x[b * 32 + i] * by[b * 32 + i] * scale
    end
  end
end

# What each part of a row gives. The four blocks are read together: the memory of
# a card gives 64 or 128 bytes at a time.
def parts_of(sums: Float32[], small: Int8[], scales: Float16[], near: Int8[], steps: Float32[], rows: Int, parts: Int)
  gpu for row in 0...rows
    for p in 0...parts
      q = row * parts + p
      at = q * 128
      from = p * 128
      one = 0
      two = 0
      three = 0
      four = 0
      for i in 0...32
        one += small[at + i] * near[from + i]
        two += small[at + 32 + i] * near[from + 32 + i]
        three += small[at + 64 + i] * near[from + 64 + i]
        four += small[at + 96 + i] * near[from + 96 + i]
      end
      sums[q] = one.to_f32 * scales[q * 4] * steps[p * 4] + two.to_f32 * scales[q * 4 + 1] * steps[p * 4 + 1] + three.to_f32 * scales[q * 4 + 2] * steps[p * 4 + 2] + four.to_f32 * scales[q * 4 + 3] * steps[p * 4 + 3]
    end
  end
end

# And the whole rows.
def rows_of(out: Float32[], first: Int, sums: Float32[], rows: Int, parts: Int)
  gpu for row in 0...rows
    let sum: Float32 = 0
    for p in 0...parts
      sum += sums[row * parts + p]
    end
    out[first + row] = sum
  end
end

# The same, with what makes `x` level.
def level_rows(out: Float32[], sums: Float32[], rows: Int, parts: Int, squares: Float32[], small: Float32, blocks: Int)
  gpu for row in 0...rows
    let sum: Float32 = 0
    for p in 0...parts
      sum += sums[row * parts + p]
    end
    let square: Float32 = 0
    for b in 0...blocks
      square += squares[b]
    end
    out[row] = sum / (square / (blocks * 32).to_f32 + small).sqrt
  end
end

# They are added to `x`.
def add_rows(x: Float32[], sums: Float32[], rows: Int, parts: Int)
  gpu for row in 0...rows
    let sum = x[row]
    for p in 0...parts
      sum += sums[row * parts + p]
    end
    x[row] = sum
  end
end

# Each head, made level and turned by the place of its piece.
def turn_one(
  out: Float32[],
  x: Float32[],
  by: Float32[],
  small: Float32,
  across: Float32[],
  along: Float32[],
  half: Int,
  seen: Int,
  heads: Int
)
  gpu for h in 0...heads
    for i in 0...half
      at = h * 2 * half
      let sum: Float32 = 0
      for j in 0...2 * half
        sum += x[at + j] * x[at + j]
      end
      scale = 1 / (sum / (2 * half).to_f32 + small).sqrt
      a = x[at + i] * scale * by[i]
      b = x[at + half + i] * scale * by[half + i]
      c = across[seen * half + i]
      s = along[seen * half + i]
      for k in 0...2
        turned = a * c - b * s
        turned = a * s + b * c if k == 1
        out[at + k * half + i] = turned
      end
    end
  end
end

# What the next pieces need, in 16 bits: they read all of it, each time. Each group
# has a table with `room` for that many pieces.
def keep(kept: Float16[], room: Int, seen: Int, x: Float32[], groups: Int, part: Int)
  gpu for g in 0...groups
    for i in 0...part
      kept[(g * room + seen) * part + i] = x[g * part + i].to_f16
    end
  end
end

# How well what each head asks goes with the answer of each piece so far. The
# heads are by groups of `shared`, which have the same answers.
def match_one(rows: Float32[], asked: Float32[], answered: Float16[], shared: Int, groups: Int, part: Int, room: Int, past: Int)
  scale = 1 / part.to_f32.sqrt
  gpu for g in 0...groups
    for u in 0...past
      for h in 0...shared
        let sum: Float32 = 0
        for i in 0...part
          sum += asked[(g * shared + h) * part + i] * answered[(g * room + u) * part + i]
        end
        rows[(g * shared + h) * past + u] = sum * scale
      end
    end
  end
end

# From scores to parts that add up to 1, for each head.
def chances_one(out: Float32[], rows: Float32[], past: Int, heads: Int)
  gpu for h in 0...heads
    let best: Float32 = -1000000
    for u in 0...past
      best = [best, rows[h * past + u]].max
    end
    let sum: Float32 = 0
    for u in 0...past
      sum += Math.exp(rows[h * past + u] - best)
    end
    by = 1 / sum
    for u in 0...past
      out[h * past + u] = Math.exp(rows[h * past + u] - best) * by
    end
  end
end

# What the heads take from the pieces so far.
def take_one(taken: Float32[], rows: Float32[], carried: Float16[], shared: Int, groups: Int, part: Int, room: Int, past: Int)
  gpu for g in 0...groups
    for i in 0...part
      for h in 0...shared
        let sum: Float32 = 0
        for u in 0...past
          sum += rows[(g * shared + h) * past + u] * carried[(g * room + u) * part + i]
        end
        taken[(g * shared + h) * part + i] = sum
      end
    end
  end
end

# As much of each row as its gate lets through.
def gated_rows(
  out: Float32[],
  sums: Float32[],
  gates: Float32[],
  rows: Int,
  parts: Int,
  squares: Float32[],
  small: Float32,
  blocks: Int
)
  gpu for row in 0...rows
    let x: Float32 = 0
    let gate: Float32 = 0
    for p in 0...parts
      x += sums[row * parts + p]
      gate += gates[row * parts + p]
    end
    let square: Float32 = 0
    for b in 0...blocks
      square += squares[b]
    end
    scale = 1 / (square / (blocks * 32).to_f32 + small).sqrt
    out[row] = gated(x * scale, gate * scale)
  end
end

def gated(x: Float32, gate: Float32) -> Float32
  x * gate / (1 + Math.exp([80, -gate].min))
end
