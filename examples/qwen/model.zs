# The model itself: a transformer of the Qwen3 family. It takes one or several
# pieces of text at a time, and keeps what the next ones need of them.
import "card.zs"
import "one.zs"
import "gguf.zs"

# How many pieces go through the model at a time.
const TOGETHER = 256

# A table of weights in 8 bits, with a scale for each 32 of them: a block. `wide`
# blocks go from a row to the next one, which is more than a row has: see `GAP`.
struct Weights
  rows: Int
  columns: Int
  wide: Int
  small: Int8[]
  scales: Float16[]

  # This table times each row of `x`: a row of `x` for each piece, and one of what
  # comes out.
  def times(x: Float32[]) -> Float32[]
    count = x.length / @columns
    let out: Float32[] = Array.new(count * @rows, 0)
    _on_cores(out, @small, @scales, x, @rows, @columns / 32, @wide, count)
    out
  end

  # The same on the card, with what `shrink` gives.
  def multiplied(out: Float16[], near: Int8[], steps: Float32[], count: Int)
    multiply(out, @small, @scales, near, steps, 1, @rows, @columns / 32, @wide, count, 0, count)
  end

  # The same for `groups` tables that have some rows already, and `room` for more.
  def carried(out: Float16[], near: Int8[], steps: Float32[], groups: Int, room: Int, start: Int, count: Int)
    multiply(out, @small, @scales, near, steps, groups, @rows / groups, @columns / 32, @wide, room, start, count)
  end

  # And added to `out`.
  def added(out: Float32[], near: Int8[], steps: Float32[], count: Int)
    multiply_more(out, @small, @scales, near, steps, @rows, @columns / 32, @wide, count)
  end

  # What each part of a row gives, for one piece alone.
  def parts(sums: Float32[], near: Int8[], steps: Float32[])
    parts_of(sums, @small, @scales, near, steps, @rows, @columns / 32 / EACH, @wide)
  end

  # One row, as it was before it was made small.
  def row(out: Float32[], to: Int, n: Int)
    for i in 0...@columns
      at = n * @wide * 32 + i
      out[to + i] = @small[at] * @scales[at / 32]
    end
  end
end

# The cores are at their best with whole numbers.
def _on_cores(
  out: Float32[],
  small: Int8[],
  scales: Float16[],
  x: Float32[],
  rows: Int,
  blocks: Int,
  wide: Int,
  count: Int
)
  let near: Int8[] = Array.new(x.length, 0)
  let steps: Float32[] = Array.new(x.length / 32, 0)
  _shrink(x, near, steps)
  parallel for row in 0...rows
    let by: Float32[] = Array.new(blocks, 0)
    for b in 0...blocks
      by[b] = scales[row * wide + b]
    end
    for t in 0...count
      out[t * rows + row] = _dot(small, row * wide, by, near, steps, t * blocks, blocks)
    end
  end
end

# The same numbers in 8 bits, each 32 of them with their own step.
def _shrink(x: Float32[], near: Int8[], steps: Float32[])
  for b in 0...steps.length
    let most: Float32 = 0
    for i in b * 32...b * 32 + 32
      most = [most, x[i].abs].max
    end
    next if most == 0

    steps[b] = most / 127
    by = 127 / most
    for i in b * 32...b * 32 + 32
      near[i] = (x[i] * by).round.clamp(-127, 127).to_i8
    end
  end
end

def _dot(small: Int8[], from: Int, by: Float32[], near: Int8[], steps: Float32[], start: Int, blocks: Int) -> Float32
  let sum: Float32 = 0
  for b in 0...blocks
    at = (from + b) * 32
    to = (start + b) * 32
    part = 0
    for i in 0...32
      part += small[at + i] * near[to + i]
    end
    sum += part.to_f32 * by[b] * steps[start + b]
  end
  sum
end

struct Layer
  before: Float32[]
  asks: Weights
  answers: Weights
  carries: Weights
  asks_level: Float32[]
  answers_level: Float32[]
  joins: Weights
  middle: Float32[]
  gate: Weights
  up: Weights
  down: Weights
  # What the pieces so far answer and carry, one row for each.
  answered: Float16[]
  carried: Float16[]
end

# Where the card works on one piece. What `read` and `scores` give for it stays
# there until the next call.
struct Desk
  x: Float32[]
  last: Float32[]
  squares: Float32[]
  near: Int8[]
  steps: Float32[]
  sums: Float32[]
  more: Float32[]
  most: Float32[]
  asked: Float32[]
  answer: Float32[]
  carry: Float32[]
  keep: Float32[]
  turned: Float32[]
  taken: Float32[]
  rows: Float32[]
  bests: Float32[]
  totals: Float32[]
  parts: Float32[]
  scores: Float32[]
end

# The same where it works on many pieces: `TOGETHER` of them at most. What one
# step gives to the next one.
struct Bench
  given: Float32[]
  x: Float32[]
  scales: Float32[]
  levels: Float32[]
  more: Float32[]
  squares: Float32[]
  near: Int8[]
  steps: Float32[]
  one: Float16[]
  two: Float16[]
  taken: Float32[]
  asked: Float16[]
  rows: Float16[]
  bests: Float32[]
  sums: Float32[]
end

struct Model
  # The numbers that stand for a piece, the heads that look back, those that share
  # what is answered, and the size of a head.
  width: Int
  heads: Int
  groups: Int
  part: Int
  small: Float32
  # The cosine and the sine of how much each pair of a head turns, for each place.
  across: Float32[]
  along: Float32[]
  pieces: Weights
  layers: Layer[]
  last: Float32[]
  out: Weights
  room: Int
  # The rows of the tables: the card fills up what it reads to whole blocks.
  lines: Int
  seen: Int
  desk: Desk
  bench: Bench

  # What the model makes of the last one of some more pieces.
  def read(pieces: Int[]) -> Float32[]
    assert(pieces.length > 0 and @seen + pieces.length <= @room, "the text is longer than #{@room} pieces")
    let out: Float32[] = []
    from = 0
    while from < pieces.length
      some = pieces.slice(from, [from + TOGETHER, pieces.length].min)
      if some.length == 1 and GPU.ready?
        out = @_read_one(some[0])
      elsif GPU.ready?
        @_read_on_card(some)
        out = @_last_of(some.length) if from + some.length == pieces.length
        @seen += some.length
      else
        out = @_read(some)
      end
      from += TOGETHER
    end
    out
  end

  # Sends all the weights to the card.
  def start
    @scores(@read([0]))
    @seen = 0
  end

  # What a whole text means, as a vector of length 1.
  def vector(ids: Int[]) -> Float32[]
    @seen = 0
    last = @read(ids)
    by = 1 / last.dot(last).to_f32.sqrt
    last.map { |x| x * by }
  end

  # How likely each piece is to come next.
  def scores(x: Float32[]) -> Float32[]
    return @out.times(x) unless GPU.ready?

    d = @desk
    shrink(d.near, d.steps, x, @width / 32)
    @out.parts(d.sums, d.near, d.steps)
    rows_of(d.scores, 0, d.sums, @out.rows, @width / 32 / EACH)
    d.scores
  end

  # The same as `_read`, for one piece, on the graphics card.
  def _read_one(piece: Int) -> Float32[]
    @pieces.row(@desk.x, 0, piece)
    for layer in @layers
      @_step(layer, @seen)
    end
    @seen += 1
    @_leveled
  end

  # What comes out of the last layer, for the piece that is on the desk.
  def _leveled -> Float32[]
    d = @desk
    squares_of(d.squares, d.x, @width / 32)
    level_one(d.last, d.x, d.squares, @last, @small, @width / 32)
    d.last
  end

  # One layer for one piece, after `seen` others.
  def _step(layer: Layer, seen: Int)
    past = seen + 1
    spans = (past + BLOCK - 1) / BLOCK
    heads = @heads
    groups = @groups
    part = @part
    d = @desk
    x = d.x
    blocks = @width / 32
    squares_of(d.squares, x, blocks)
    shrink_one(d.near, d.steps, x, layer.before, blocks)
    layer.asks.parts(d.sums, d.near, d.steps)
    layer.answers.parts(d.more, d.near, d.steps)
    layer.carries.parts(d.most, d.near, d.steps)
    level_rows(d.asked, d.sums, heads * part, blocks / EACH, d.squares, @small, blocks)
    level_rows(d.answer, d.more, groups * part, blocks / EACH, d.squares, @small, blocks)
    level_rows(d.carry, d.most, groups * part, blocks / EACH, d.squares, @small, blocks)
    turn_one(d.turned, d.asked, layer.asks_level, @small, @across, @along, part / 2, seen, heads)
    turn_one(d.keep, d.answer, layer.answers_level, @small, @across, @along, part / 2, seen, groups)
    keep(layer.carried, @lines, seen, d.carry, groups, part)
    keep(layer.answered, @lines, seen, d.keep, groups, part)
    match_one(d.rows, d.turned, layer.answered, heads / groups, groups, part, @lines, past, spans * BLOCK)
    bests_one(d.bests, d.rows, heads * spans)
    chances_one(d.rows, d.totals, d.bests, spans, heads)
    take_one(d.parts, d.rows, layer.carried, heads / groups, groups, part, @lines, spans)
    taken_one(d.taken, d.parts, d.totals, heads / groups, groups, part, spans)
    shrink(d.near, d.steps, d.taken, heads * part / 32)
    layer.joins.parts(d.sums, d.near, d.steps)
    add_rows(x, d.sums, @width, heads * part / 32 / EACH)

    squares_of(d.squares, x, blocks)
    shrink_one(d.near, d.steps, x, layer.middle, blocks)
    layer.gate.parts(d.more, d.near, d.steps)
    layer.up.parts(d.sums, d.near, d.steps)
    gated_rows(d.taken, d.sums, d.more, layer.up.rows, blocks / EACH, d.squares, @small, blocks)
    shrink(d.near, d.steps, d.taken, layer.up.rows / 32)
    layer.down.parts(d.sums, d.near, d.steps)
    add_rows(x, d.sums, @width, layer.up.rows / 32 / EACH)
  end

  # The same as `_read`, on the graphics card. What comes out of the last layer but
  # one stays there: `_last_of` only needs one piece of it.
  def _read_on_card(pieces: Int[])
    count = pieces.length
    seen = @seen
    # The card multiplies matrices of 16 by 16: a table has some more at its ends.
    across = (count + BLOCK - 1) / BLOCK * BLOCK
    heads = @heads
    groups = @groups
    shared = heads / groups
    part = @part
    t = @bench
    x = t.x
    for n in 0...count
      @pieces.row(t.given, n * @width, pieces[n])
    end
    copy(x, t.given, across * @width)
    blocks = @width / 32
    for l in 0...@layers.length
      layer = @layers[l]
      shrink_level(t.near, t.steps, t.squares, x, layer.before, blocks, across)
      level_steps(t.steps, t.squares, @small, blocks, across)
      ends = l == @layers.length - 1
      layer.answers.multiplied(t.one, t.near, t.steps, across)
      layer.asks.multiplied(t.two, t.near, t.steps, across) unless ends
      layer.carries.carried(layer.carried, t.near, t.steps, groups, @lines, seen, across)
      squares_of_heads(t.squares, t.one, across * groups)
      squares_of_heads(t.sums, t.two, across * heads) unless ends
      levels_of_heads(t.levels, t.squares, @small, across * groups)
      levels_of_heads(t.more, t.sums, @small, across * heads) unless ends
      turn_answers(layer.answered, t.one, t.levels, layer.answers_level, @across, @along, seen, groups, @lines, across)
      turn_asked(t.asked, t.two, t.more, layer.asks_level, @across, @along, seen, heads, across) unless ends
      break if ends

      for h in 0...shared
        from = 0
        while from < across
          some = [CHUNK, across - from].min
          wide = (seen + [from + some, count].min + BLOCK - 1) / BLOCK * BLOCK
          match_all(t.rows, t.asked, layer.answered, h, shared, groups, part, @lines, seen, wide, across, from, some)
          best_of(t.sums, t.rows, groups * wide / BLOCK, some)
          best_of_all(t.bests, t.sums, wide / BLOCK, groups, some)
          likely(t.rows, t.sums, t.bests, groups * wide / BLOCK, some)
          scales_of_all(t.scales, t.sums, wide / BLOCK, groups, some)
          take_all(t.taken, t.rows, t.scales, layer.carried, h, shared, groups, part, @lines, wide, from, some)
          from += some
        end
      end
      shrink(t.near, t.steps, t.taken, across * heads * part / 32)
      layer.joins.added(x, t.near, t.steps, across)

      shrink_level(t.near, t.steps, t.squares, x, layer.middle, blocks, across)
      level_steps(t.steps, t.squares, @small, blocks, across)
      layer.gate.multiplied(t.one, t.near, t.steps, across)
      layer.up.multiplied(t.two, t.near, t.steps, across)
      shrink_gated(t.near, t.steps, t.two, t.one, across * layer.up.rows / 32)
      layer.down.added(x, t.near, t.steps, across)
    end
  end

  # What the model makes of the last one of some pieces, once they are read.
  def _last_of(count: Int) -> Float32[]
    row_of(@desk.x, @bench.x, count - 1, @width)
    @_step(@layers[@layers.length - 1], @seen + count - 1)
    @_leveled
  end

  def _read(pieces: Int[]) -> Float32[]
    let x: Float32[] = Array.new(pieces.length * @width, 0)
    for t in 0...pieces.length
      @pieces.row(x, t * @width, pieces[t])
    end
    for layer in @layers
      _add(x, @_look(layer, _level(x, layer.before, @small)))
      _add(x, @_think(layer, _level(x, layer.middle, @small)))
    end
    @seen += pieces.length
    _level(x.slice(x.length - @width), @last, @small)
  end

  # What each piece takes from those before it, and from itself.
  def _look(layer: Layer, x: Float32[]) -> Float32[]
    part = @part
    count = x.length / @width
    seen = @seen
    asked = layer.asks.times(x)
    answer = layer.answers.times(x)
    carry = layer.carries.times(x)
    _level_and_turn(asked, layer.asks_level, @small, @across, @along, seen, count)
    _level_and_turn(answer, layer.answers_level, @small, @across, @along, seen, count)
    answered = layer.answered
    carried = layer.carried
    groups = @groups
    room = @lines
    for t in 0...count
      for g in 0...groups
        for i in 0...part
          answered[(g * room + seen + t) * part + i] = answer[(t * groups + g) * part + i].to_f16
          carried[(g * room + seen + t) * part + i] = carry[(t * groups + g) * part + i].to_f16
        end
      end
    end

    heads = @heads
    shared = heads / @groups
    let taken: Float32[] = Array.new(count * heads * part, 0)
    parallel for n in 0...count * heads
      # One head of one piece, which sees those up to itself.
      past = seen + n / heads + 1
      at = n % heads / shared * room
      let row: Float32[] = Array.new(past, 0)
      let one: Float32[] = Array.new(part, 0)
      for u in 0...past
        for i in 0...part
          one[i] = answered[(at + u) * part + i]
        end
        row[u] = asked.slice(n * part, n * part + part).dot(one).to_f32
      end
      _chances(row, 1 / part.to_f32.sqrt)
      let mine: Float32[] = Array.new(part, 0)
      for u in 0...past
        by = row[u]
        for i in 0...part
          mine[i] += by * carried[(at + u) * part + i]
        end
      end
      for i in 0...part
        taken[n * part + i] = mine[i]
      end
    end
    layer.joins.times(taken)
  end

  def _think(layer: Layer, x: Float32[]) -> Float32[]
    gate = layer.gate.times(x)
    up = layer.up.times(x)
    parallel for i in 0...up.length
      up[i] *= gate[i] / (1 + Math.exp(-gate[i]))
    end
    layer.down.times(up)
  end
end

def _add(x: Float32[], y: Float32[])
  for i in 0...x.length
    x[i] += y[i]
  end
end

# Each row with a mean square of 1, then as much of each number as `by` says.
def _level(x: Float32[], by: Float32[], small: Float32) -> Float32[]
  width = by.length
  let out: Float32[] = Array.new(x.length, 0)
  parallel for t in 0...x.length / width
    let sum: Float32 = 0
    for i in 0...width
      sum += x[t * width + i] * x[t * width + i]
    end
    scale = 1 / (sum / width + small).sqrt
    for i in 0...width
      out[t * width + i] = x[t * width + i] * scale * by[i]
    end
  end
  out
end

# Each head, made level, then turned by the place of its piece.
def _level_and_turn(
  x: Float32[],
  by: Float32[],
  small: Float32,
  across: Float32[],
  along: Float32[],
  seen: Int,
  count: Int
)
  part = by.length
  heads = x.length / part / count
  half = part / 2
  parallel for n in 0...count * heads
    at = n * part
    place = seen + n / heads
    let sum: Float32 = 0
    for i in 0...part
      sum += x[at + i] * x[at + i]
    end
    scale = 1 / (sum / part + small).sqrt
    let head: Float32[] = Array.new(part, 0)
    for i in 0...part
      head[i] = x[at + i] * scale * by[i]
    end
    for i in 0...half
      c = across[place * half + i]
      s = along[place * half + i]
      a = head[i]
      b = head[half + i]
      head[i] = a * c - b * s
      head[half + i] = a * s + b * c
    end
    for i in 0...part
      x[at + i] = head[i]
    end
  end
end

# From scores to parts that add up to 1.
def _chances(row: Float32[], scale: Float32)
  best = row.max ?? 0
  for i in 0...row.length
    row[i] = Math.exp((row[i] - best) * scale)
  end
  by = 1 / row.sum.to_f32
  for i in 0...row.length
    row[i] *= by
  end
end

# How many blocks to leave empty after a row. The memory of a card is in several
# parts, that take turns every few hundred bytes: when the rows are 1,024 bytes
# apart, all the ones that the card reads together are in the same part, and the
# others wait. Four blocks more, 128 bytes, are enough to spread them; the widest
# table goes better with eight.
const GAP = 4

def _weights(file: Gguf, name: String, gap: Int) -> Weights
  t = file.table(name)
  assert(t.kind == 8, "#{name} is not in 8 bits (Q8_0)")
  assert(t.sizes[0] % (32 * EACH) == 0, "#{name} has rows of #{t.sizes[0]} numbers: a multiple of #{32 * EACH} is needed")
  rows = t.sizes[1]
  blocks = t.sizes[0] / 32
  wide = blocks + gap
  let small: Int8[] = Array.new(rows * wide * 32, 0)
  let scales: Float16[] = Array.new(rows * wide, 0)
  arena
    bytes = file.bytes(t, rows * blocks * 34)
    parallel for row in 0...rows
      for b in 0...wide
        next if b >= blocks

        at = (row * blocks + b) * 34
        scales[row * wide + b] = Float16.from_bytes([bytes[at], bytes[at + 1]])[0].to_f16
        for i in 0...32
          small[(row * wide + b) * 32 + i] = ((bytes[at + 2 + i] ^ 128) - 128).to_i8
        end
      end
    end
  end
  Weights.new(rows: rows, columns: t.sizes[0], wide: wide, small: small, scales: scales)
end

const CHUNK = 128

# The model of a file, for a text of `most` pieces.
def model_of(file: Gguf, most: Int) -> Model
  room = (most + BLOCK - 1) / BLOCK * BLOCK
  kind = file.texts["general.architecture"]
  throw "the model is a `#{kind}`, and this program knows `qwen3`" if kind != "qwen3"

  part = file.int("qwen3.attention.key_length")
  throw "the heads of the model have #{part} numbers, and this program knows #{HEAD}" if part != HEAD

  groups = file.int("qwen3.attention.head_count_kv")
  base = file.number("qwen3.rope.freq_base")
  half = part / 2
  lines = room + 3 * BLOCK
  let across: Float32[] = Array.new(lines * half, 0)
  let along: Float32[] = Array.new(lines * half, 0)
  parallel for place in 0...lines
    for i in 0...half
      angle = place / base.pow(2.0 * i / part)
      across[place * half + i] = Math.cos(angle).to_f32
      along[place * half + i] = Math.sin(angle).to_f32
    end
  end
  let layers: Layer[] = []
  for l in 0...file.int("qwen3.block_count")
    at = "blk.#{l}."
    layers.push(
      Layer.new(
        before: file.floats(at + "attn_norm.weight"),
        asks: _weights(file, at + "attn_q.weight", GAP),
        answers: _weights(file, at + "attn_k.weight", GAP),
        carries: _weights(file, at + "attn_v.weight", GAP),
        asks_level: file.floats(at + "attn_q_norm.weight"),
        answers_level: file.floats(at + "attn_k_norm.weight"),
        joins: _weights(file, at + "attn_output.weight", GAP),
        middle: file.floats(at + "ffn_norm.weight"),
        gate: _weights(file, at + "ffn_gate.weight", GAP),
        up: _weights(file, at + "ffn_up.weight", GAP),
        down: _weights(file, at + "ffn_down.weight", 2 * GAP),
        answered: Array.new(lines * groups * part, 0),
        carried: Array.new(lines * groups * part, 0)
    )
    )
  end
  # The card reads this one all at once, for one piece at a time.
  pieces = _weights(file, "token_embd.weight", 0)
  # Small models use one table for both ways.
  out = pieces
  out = _weights(file, "output.weight", 0) if file.tables.has_key("output.weight")
  width = file.int("qwen3.embedding_length")
  heads = file.int("qwen3.attention.head_count")
  # The widest row of numbers that a table takes, and the most sums of parts.
  wide = [layers[0].up.rows, heads * part].max
  parts = [wide, out.rows].max * width / 32 / EACH
  desk = Desk.new(
    x: Array.new(width, 0),
    last: Array.new(width, 0),
    squares: Array.new(width / 32, 0),
    near: Array.new(wide, 0),
    steps: Array.new(wide / 32, 0),
    sums: Array.new(parts, 0),
    more: Array.new(wide * width / 32 / EACH, 0),
    most: Array.new(wide * width / 32 / EACH, 0),
    asked: Array.new(heads * part, 0),
    answer: Array.new(groups * part, 0),
    carry: Array.new(groups * part, 0),
    keep: Array.new(groups * part, 0),
    turned: Array.new(heads * part, 0),
    taken: Array.new(wide, 0),
    rows: Array.new(heads * room, 0),
    bests: Array.new(heads * room / BLOCK, 0),
    totals: Array.new(heads * room / BLOCK, 0),
    parts: Array.new(heads * part * room / BLOCK, 0),
    scores: Array.new(out.rows, 0)
  )
  bench = Bench.new(
    given: Array.new(TOGETHER * width, 0),
    x: Array.new(TOGETHER * width, 0),
    scales: Array.new(TOGETHER * heads, 0),
    levels: Array.new(TOGETHER * heads, 0),
    more: Array.new(TOGETHER * heads, 0),
    squares: Array.new(TOGETHER * [width / 32, heads * HEAD / 16].max, 0),
    near: Array.new(TOGETHER * wide, 0),
    steps: Array.new(TOGETHER * wide / 32, 0),
    one: Array.new(TOGETHER * wide, 0),
    two: Array.new(TOGETHER * wide, 0),
    taken: Array.new(TOGETHER * heads * part, 0),
    asked: Array.new(TOGETHER * heads * part, 0),
    rows: Array.new(TOGETHER * heads * room, 0),
    bests: Array.new(TOGETHER * heads * room / BLOCK, 0),
    sums: Array.new(TOGETHER * heads * room / BLOCK, 0)
  )
  model = Model.new(
    width: width,
    heads: heads,
    groups: groups,
    part: part,
    small: file.number("qwen3.attention.layer_norm_rms_epsilon").to_f32,
    across: across,
    along: along,
    pieces: pieces,
    layers: layers,
    last: file.floats("output_norm.weight"),
    out: out,
    room: room,
    lines: lines,
    seen: 0,
    desk: desk,
    bench: bench
  )
  model.start if GPU.ready?
  model
end
