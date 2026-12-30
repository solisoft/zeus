# The steps of the model for one piece alone, on a graphics card. All the weights
# go through it for each piece that the model writes: what counts is how fast the
# card reads its memory, and how few times a loop has to wait for another one.
import "card.zs"

# A row of a table is cut in parts of `EACH` blocks of 32 numbers, that the card
# reads side by side. Its memory likes this size best: a turn that reads 256 bytes
# that follow gets them faster than two turns that read half of them.
const EACH = 8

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

# What each part of a row gives.
def parts_of(
  sums: Float32[],
  small: Int8[],
  scales: Float16[],
  near: Int8[],
  steps: Float32[],
  rows: Int,
  parts: Int,
  wide: Int
)
  gpu for row in 0...rows
    for p in 0...parts
      let sum: Float32 = 0
      for s in 0...EACH
        b = p * EACH + s
        at = (row * wide + b) * 32
        part = 0
        for i in 0...32
          part += small[at + i] * near[b * 32 + i]
        end
        sum += part.to_f32 * scales[row * wide + b] * steps[b]
      end
      sums[row * parts + p] = sum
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

# How well what each head asks goes with the answer of each piece so far, of which
# there are `past`, and far below for the others up to `wide`. The heads are by
# groups of `shared`, which have the same answers.
def match_one(
  rows: Float32[],
  asked: Float32[],
  answered: Float16[],
  shared: Int,
  groups: Int,
  part: Int,
  room: Int,
  past: Int,
  wide: Int
)
  scale = 1 / part.to_f32.sqrt
  gpu for g in 0...groups
    for u in 0...wide
      for h in 0...shared
        let sum: Float32 = 0
        for i in 0...part
          sum += asked[(g * shared + h) * part + i] * answered[(g * room + u) * part + i]
        end
        let score: Float32 = -1000000
        score = sum * scale if u < past
        rows[(g * shared + h) * wide + u] = score
      end
    end
  end
end

# From scores to parts that add up to 1, for each head. The pieces go by `BLOCK`,
# that the card takes side by side: first the best score of each block.
def bests_one(bests: Float32[], rows: Float32[], blocks: Int)
  gpu for b in 0...blocks
    let best: Float32 = -1000000
    for i in 0...BLOCK
      best = [best, rows[b * BLOCK + i]].max
    end
    bests[b] = best
  end
end

# Then how likely each score is, next to the best one, and the sum of each block.
def chances_one(rows: Float32[], sums: Float32[], bests: Float32[], blocks: Int, heads: Int)
  gpu for h in 0...heads
    for b in 0...blocks
      let best: Float32 = -1000000
      for i in 0...blocks
        best = [best, bests[h * blocks + i]].max
      end
      let sum: Float32 = 0
      for i in 0...BLOCK
        chance = Math.exp(rows[(h * blocks + b) * BLOCK + i] - best)
        rows[(h * blocks + b) * BLOCK + i] = chance
        sum += chance
      end
      sums[h * blocks + b] = sum
    end
  end
end

# What the heads take from the pieces so far: first from each block of them.
def take_one(
  parts: Float32[],
  rows: Float32[],
  carried: Float16[],
  shared: Int,
  groups: Int,
  part: Int,
  room: Int,
  blocks: Int
)
  gpu for g in 0...groups
    for i in 0...part
      for b in 0...blocks
        for h in 0...shared
          let sum: Float32 = 0
          for u in 0...BLOCK
            sum += rows[((g * shared + h) * blocks + b) * BLOCK + u] * carried[(g * room + b * BLOCK + u) * part + i]
          end
          parts[((g * part + i) * blocks + b) * shared + h] = sum
        end
      end
    end
  end
end

# Then from all of them, for chances that add up to 1.
def taken_one(taken: Float32[], parts: Float32[], sums: Float32[], shared: Int, groups: Int, part: Int, blocks: Int)
  gpu for g in 0...groups
    for i in 0...part
      for h in 0...shared
        let sum: Float32 = 0
        let all: Float32 = 0
        for b in 0...blocks
          sum += parts[((g * part + i) * blocks + b) * shared + h]
          all += sums[(g * shared + h) * blocks + b]
        end
        taken[(g * shared + h) * part + i] = sum / all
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
