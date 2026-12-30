# The steps of the model for a graphics card, which reads many pieces of text at
# a time. The numbers stay there from the first loop to the last one: only the
# pieces go there, and what the model makes of the last one comes back.
#
# No loop here can fail once it has started, so the card gets them one after the
# other, and the program only waits for the last one.

import "one.zs"

# How many scores that follow are together, in the steps that make parts of them.
const BLOCK = 32

# As much of each number of `x` as `by` says, in 8 bits: each block of 32 numbers
# has its own step. The sums of their squares are for `level_steps`.
def shrink_level(
  near: Int8[],
  steps: Float32[],
  squares: Float32[],
  x: Float32[],
  by: Float32[],
  blocks: Int,
  count: Int
)
  gpu for t in 0...count
    for b in 0...blocks
      let most: Float32 = 0
      let sum: Float32 = 0
      for i in 0...32
        most = [most, (x[(t * blocks + b) * 32 + i] * by[b * 32 + i]).abs].max
        sum += x[(t * blocks + b) * 32 + i] * x[(t * blocks + b) * 32 + i]
      end
      let to: Float32 = 0
      to = 127 / most if most > 0
      for i in 0...32
        y = x[(t * blocks + b) * 32 + i] * by[b * 32 + i] * to
        near[(t * blocks + b) * 32 + i] = [127, [-127, y].max].min.round.to_i8
      end
      steps[t * blocks + b] = most / 127
      squares[t * blocks + b] = sum
    end
  end
end

# Then the steps are those of rows whose mean square is 1.
def level_steps(steps: Float32[], squares: Float32[], small: Float32, blocks: Int, count: Int)
  gpu for t in 0...count
    for b in 0...blocks
      let sum: Float32 = 0
      for i in 0...blocks
        sum += squares[t * blocks + i]
      end
      steps[t * blocks + b] *= 1 / (sum / (blocks * 32).to_f32 + small).sqrt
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
def shrink_gated(near: Int8[], steps: Float32[], x: Float16[], gate: Float16[], count: Int)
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

# A table of weights times each row of `near`: `blocks` blocks of 32 numbers, and
# `wide` from one row of the weights to the next. What comes out is `groups` tables of `room` rows, and these answers go after the `start`
# first rows of each.
def multiply(
  out: Float16[],
  small: Int8[],
  scales: Float16[],
  near: Int8[],
  steps: Float32[],
  groups: Int,
  rows: Int,
  blocks: Int,
  wide: Int,
  room: Int,
  start: Int,
  count: Int
)
  gpu for g in 0...groups
    for row in 0...rows
      for t in 0...count
        let sum: Float32 = 0
        for b in 0...blocks
          at = ((g * rows + row) * wide + b) * 32
          from = (t * blocks + b) * 32
          part = 0
          for i in 0...32
            part += small[at + i] * near[from + i]
          end
          sum += part.to_f32 * scales[(g * rows + row) * wide + b] * steps[t * blocks + b]
        end
        out[(g * room + start + t) * rows + row] = sum.to_f16
      end
    end
  end
end

# The same, added to what is there.
def multiply_more(
  out: Float32[],
  small: Int8[],
  scales: Float16[],
  near: Int8[],
  steps: Float32[],
  rows: Int,
  blocks: Int,
  wide: Int,
  count: Int
)
  gpu for row in 0...rows
    for t in 0...count
      let sum: Float32 = 0
      for b in 0...blocks
        at = (row * wide + b) * 32
        from = (t * blocks + b) * 32
        part = 0
        for i in 0...32
          part += small[at + i] * near[from + i]
        end
        sum += part.to_f32 * scales[row * wide + b] * steps[t * blocks + b]
      end
      out[t * rows + row] += sum
    end
  end
end

# One row of a table.
def row_of(out: Float32[], x: Float32[], row: Int, width: Int)
  gpu for i in 0...width
    out[i] = x[row * width + i]
  end
end

def copy(x: Float32[], from: Float32[], count: Int)
  gpu for i in 0...count
    x[i] = from[i]
  end
end

# The heads of a model of this family have this many numbers.
const HEAD = 128

# The sum of the squares of each 16 numbers of the heads.
def squares_of_heads(squares: Float32[], x: Float16[], count: Int)
  gpu for b in 0...count * 8
    let sum: Float32 = 0
    for i in 0...16
      sum += x[b * 16 + i] * x[b * 16 + i]
    end
    squares[b] = sum
  end
end

# Then what makes each head level.
def levels_of_heads(levels: Float32[], squares: Float32[], small: Float32, count: Int)
  gpu for h in 0...count
    let sum: Float32 = 0
    for b in 0...8
      sum += squares[h * 8 + b]
    end
    levels[h] = 1 / (sum / 128 + small).sqrt
  end
end

# Each head, made level, then turned by the place of its piece: the first half of
# its numbers goes with the other one. The answers of a group are together, and go
# after those of the `seen` pieces before: there is `room` for more.
def turn_answers(
  out: Float16[],
  x: Float16[],
  levels: Float32[],
  by: Float32[],
  across: Float32[],
  along: Float32[],
  seen: Int,
  heads: Int,
  room: Int,
  count: Int
)
  gpu for h in 0...heads
    for t in 0...count
      for b in 0...8
        at = ((t * heads + h) * 16 + b) * 8
        to = ((h * room + seen + t) * 16 + b) * 8
        level = levels[t * heads + h]
        for i in 0...8
          a = x[at + i] * level * by[b * 8 + i]
          c = x[at + 64 + i] * level * by[64 + b * 8 + i]
          near = across[(seen + t) * 64 + b * 8 + i]
          far = along[(seen + t) * 64 + b * 8 + i]
          out[to + i] = (a * near - c * far).to_f16
          out[to + 64 + i] = (a * far + c * near).to_f16
        end
      end
    end
  end
end

# The same for what the heads ask, with all that one head asks together.
def turn_asked(
  out: Float16[],
  x: Float16[],
  levels: Float32[],
  by: Float32[],
  across: Float32[],
  along: Float32[],
  seen: Int,
  heads: Int,
  count: Int
)
  gpu for h in 0...heads
    for t in 0...count
      for b in 0...8
        at = ((t * heads + h) * 16 + b) * 8
        to = ((h * count + t) * 16 + b) * 8
        level = levels[t * heads + h]
        for i in 0...8
          a = x[at + i] * level * by[b * 8 + i]
          c = x[at + 64 + i] * level * by[64 + b * 8 + i]
          near = across[(seen + t) * 64 + b * 8 + i]
          far = along[(seen + t) * 64 + b * 8 + i]
          out[to + i] = (a * near - c * far).to_f16
          out[to + 64 + i] = (a * far + c * near).to_f16
        end
      end
    end
  end
end

# How well what a head asks goes with the answer of each piece, for `count` pieces
# that ask. A piece only sees those up to itself: the others are far below. The
# heads are by groups of `shared`, which have the same answers: this does one head
# of each group.
def match_all(
  rows: Float16[],
  asked: Float16[],
  answered: Float16[],
  head: Int,
  shared: Int,
  groups: Int,
  part: Int,
  room: Int,
  seen: Int,
  wide: Int,
  all: Int,
  from: Int,
  count: Int
)
  scale = 1 / part.to_f32.sqrt
  gpu for g in 0...groups
    for t in 0...count
      for u in 0...wide
        let sum: Float32 = 0
        for i in 0...part
          sum += asked[((g * shared + head) * all + from + t) * part + i] * answered[(g * room + u) * part + i]
        end
        let score: Float32 = -60000
        score = sum * scale if u <= seen + from + t
        rows[(g * wide + u) * count + t] = score.to_f16
      end
    end
  end
end

# From scores to what adds up to 1, in three steps that the card has many turns
# for. First the best score of each `BLOCK` that follow, in `tops`.
def best_of(tops: Float32[], rows: Float16[], blocks: Int, count: Int)
  gpu for b in 0...blocks
    for t in 0...count
      let best: Float32 = -60000
      for i in 0...BLOCK
        best = [best, rows[(b * BLOCK + i) * count + t]].max
      end
      tops[b * count + t] = best
    end
  end
end

# Then the best one of all the blocks of a head, which each of them gets.
def best_of_all(bests: Float32[], tops: Float32[], blocks: Int, heads: Int, count: Int)
  gpu for h in 0...heads
    for t in 0...count
      let best: Float32 = -60000
      for b in 0...blocks
        best = [best, tops[(h * blocks + b) * count + t]].max
      end
      for b in 0...blocks
        bests[(h * blocks + b) * count + t] = best
      end
    end
  end
end

# How likely each score is, next to the best one, and the sum of each block.
def likely(rows: Float16[], sums: Float32[], bests: Float32[], blocks: Int, count: Int)
  gpu for b in 0...blocks
    for t in 0...count
      best = bests[b * count + t]
      let sum: Float32 = 0
      for i in 0...BLOCK
        part = Math.exp(rows[(b * BLOCK + i) * count + t] - best)
        sum += part
        rows[(b * BLOCK + i) * count + t] = part.to_f16
      end
      sums[b * count + t] = sum
    end
  end
end

# What brings the sum of all the blocks of a head to 1.
def scales_of_all(scales: Float32[], sums: Float32[], blocks: Int, heads: Int, count: Int)
  gpu for h in 0...heads
    for t in 0...count
      let sum: Float32 = 0
      for b in 0...blocks
        sum += sums[(h * blocks + b) * count + t]
      end
      scales[h * count + t] = 1 / sum
    end
  end
end

# What these heads take from the pieces that they see.
def take_all(
  taken: Float32[],
  rows: Float16[],
  scales: Float32[],
  carried: Float16[],
  head: Int,
  shared: Int,
  groups: Int,
  part: Int,
  room: Int,
  wide: Int,
  from: Int,
  count: Int
)
  first = from * groups * shared * part
  gpu for g in 0...groups
    for t in 0...count
      for i in 0...part
        let sum: Float32 = 0
        for u in 0...wide
          sum += rows[(g * wide + u) * count + t] * carried[(g * room + u) * part + i]
        end
        taken[first + ((t * groups + g) * shared + head) * part + i] = sum * scales[g * count + t]
      end
    end
  end
end
