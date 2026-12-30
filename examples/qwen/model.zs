# The model itself: a transformer of the Qwen3 family. It takes one or several
# pieces of text at a time, and keeps what the next ones need of them.
import "card.zs"
import "gguf.zs"

# From how many pieces at a time the graphics card reads them.
const MANY = 16
# How many pieces go through the model at a time.
const TOGETHER = 256

# A table of weights in 8 bits, with a scale for each 32 of them.
struct Weights
  rows: Int
  columns: Int
  small: Int8[]
  scales: Float32[]

  # This table times each row of `x`: a row of `x` for each piece, and one of what
  # comes out.
  def times(x: Float32[]) -> Float32[]
    count = x.length / @columns
    let out: Float32[] = Array.new(count * @rows, 0)
    _on_cores(out, @small, @scales, x, @rows, @columns / 32, count)
    out
  end

  # The same on the card, with what `shrink` gives.
  def multiplied(out: Float32[], near: Int8[], steps: Float32[], start: Int, count: Int)
    multiply(out, @small, @scales, near, steps, @rows, @columns / 32, start, count)
  end

  # One row, as it was before it was made small.
  def row(out: Float32[], to: Int, n: Int)
    for i in 0...@columns
      at = n * @columns + i
      out[to + i] = @small[at] * @scales[at / 32]
    end
  end
end

# The cores are at their best with whole numbers.
def _on_cores(out: Float32[], small: Int8[], scales: Float32[], x: Float32[], rows: Int, blocks: Int, count: Int)
  let near: Int8[] = Array.new(x.length, 0)
  let steps: Float32[] = Array.new(x.length / 32, 0)
  _shrink(x, near, steps)
  parallel for row in 0...rows
    for t in 0...count
      out[t * rows + row] = _dot(small, scales, row * blocks, near, steps, t * blocks, blocks)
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

def _dot(small: Int8[], scales: Float32[], from: Int, near: Int8[], steps: Float32[], start: Int, blocks: Int) -> Float32
  let sum: Float32 = 0
  for b in 0...blocks
    at = (from + b) * 32
    to = (start + b) * 32
    part = 0
    for i in 0...32
      part += small[at + i] * near[to + i]
    end
    sum += part.to_f32 * scales[from + b] * steps[start + b]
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
  answered: Float32[]
  carried: Float32[]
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
  seen: Int

  # What the model makes of the last one of some more pieces.
  def read(pieces: Int[]) -> Float32[]
    assert(pieces.length > 0 and @seen + pieces.length <= @room, "the text is longer than #{@room} pieces")
    let out: Float32[] = []
    from = 0
    while from < pieces.length
      some = pieces.slice(from, [from + TOGETHER, pieces.length].min)
      if some.length >= MANY and GPU.ready?
        out = @_read_on_card(some)
      else
        out = @_read(some)
      end
      from += TOGETHER
    end
    out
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
    @out.times(x)
  end

  # The same as `_read`, on the graphics card.
  def _read_on_card(pieces: Int[]) -> Float32[]
    count = pieces.length
    past = @seen + count
    let x: Float32[] = Array.new(count * @width, 0)
    for t in 0...count
      @pieces.row(x, t * @width, pieces[t])
    end
    # What the steps give to each other, with room for the largest one.
    heads = @heads
    groups = @groups
    part = @part
    most = [@layers[0].up.rows, heads * part].max * count
    let made: Float32[] = Array.new(x.length, 0)
    let scales: Float32[] = Array.new(count, 0)
    let near: Int8[] = Array.new(most, 0)
    let steps: Float32[] = Array.new(most / 32, 0)
    let one: Float32[] = Array.new(most, 0)
    let two: Float32[] = Array.new(most, 0)
    let rows: Float32[] = Array.new(count * heads * past, 0)
    let parts: Float32[] = Array.new(rows.length, 0)
    blocks = @width / 32
    for layer in @layers
      scales_of(scales, x, @width, @small, count)
      shrink_level(near, steps, x, scales, layer.before, blocks, count)
      layer.asks.multiplied(one, near, steps, 0, count)
      turn(two, one, layer.asks_level, @small, @across, @along, part / 2, @seen, 0, heads, count)
      layer.answers.multiplied(one, near, steps, 0, count)
      turn(layer.answered, one, layer.answers_level, @small, @across, @along, part / 2, @seen, @seen, groups, count)
      layer.carries.multiplied(layer.carried, near, steps, @seen, count)
      for h in 0...heads
        match_all(rows, two, layer.answered, h, heads, h * groups / heads, groups, part, @seen, past, count)
      end
      chances(parts, rows, past, heads * count)
      for h in 0...heads
        take_all(one, parts, layer.carried, h, heads, h * groups / heads, groups, part, past, count)
      end
      shrink(near, steps, one, count * heads * part / 32)
      layer.joins.multiplied(made, near, steps, 0, count)
      add(x, made, x.length)

      scales_of(scales, x, @width, @small, count)
      shrink_level(near, steps, x, scales, layer.middle, blocks, count)
      layer.gate.multiplied(one, near, steps, 0, count)
      layer.up.multiplied(two, near, steps, 0, count)
      shrink_gated(near, steps, two, one, count * layer.up.rows / 32)
      layer.down.multiplied(made, near, steps, 0, count)
      add(x, made, x.length)
    end
    @seen = past
    _level(x.slice(x.length - @width), @last, @small)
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
    size = @groups * part
    for i in 0...count * size
      answered[seen * size + i] = answer[i]
      carried[seen * size + i] = carry[i]
    end

    heads = @heads
    shared = heads / @groups
    let taken: Float32[] = Array.new(count * heads * part, 0)
    parallel for n in 0...count * heads
      # One head of one piece, which sees those up to itself.
      past = seen + n / heads + 1
      at = n % heads / shared * part
      let row: Float32[] = Array.new(past, 0)
      for u in 0...past
        row[u] = _match(asked, n * part, answered, u * size + at, part)
      end
      _chances(row, 1 / part.to_f32.sqrt)
      let mine: Float32[] = Array.new(part, 0)
      for u in 0...past
        by = row[u]
        for i in 0...part
          mine[i] += by * carried[u * size + at + i]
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

def _match(a: Float32[], from: Int, b: Float32[], at: Int, count: Int) -> Float32
  sums = Float32x8.new(0)
  for i in 0...count / 8
    sums += a.load(from + i * 8) * b.load(at + i * 8)
  end
  sums.sum.to_f32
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

def _weights(file: Gguf, name: String) -> Weights
  t = file.table(name)
  assert(t.kind == 8, "#{name} is not in 8 bits (Q8_0)")
  count = t.count
  bytes = file.file.byteslice(file.start + t.at, count / 32 * 34).bytes
  let small: Int8[] = Array.new(count, 0)
  let scales: Float32[] = Array.new(count / 32, 0)
  parallel for b in 0...scales.length
    at = b * 34
    scales[b] = Float16.from_bytes([bytes[at], bytes[at + 1]])[0]
    for i in 0...32
      small[b * 32 + i] = ((bytes[at + 2 + i] ^ 128) - 128).to_i8
    end
  end
  Weights.new(rows: t.sizes[1], columns: t.sizes[0], small: small, scales: scales)
end

# The model of a file, for a text of `room` pieces at most.
def model_of(file: Gguf, room: Int) -> Model
  kind = file.texts["general.architecture"]
  throw "the model is a `#{kind}`, and this program knows `qwen3`" if kind != "qwen3"

  part = file.int("qwen3.attention.key_length")
  groups = file.int("qwen3.attention.head_count_kv")
  base = file.number("qwen3.rope.freq_base")
  half = part / 2
  let across: Float32[] = Array.new(room * half, 0)
  let along: Float32[] = Array.new(room * half, 0)
  parallel for place in 0...room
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
        asks: _weights(file, at + "attn_q.weight"),
        answers: _weights(file, at + "attn_k.weight"),
        carries: _weights(file, at + "attn_v.weight"),
        asks_level: file.floats(at + "attn_q_norm.weight"),
        answers_level: file.floats(at + "attn_k_norm.weight"),
        joins: _weights(file, at + "attn_output.weight"),
        middle: file.floats(at + "ffn_norm.weight"),
        gate: _weights(file, at + "ffn_gate.weight"),
        up: _weights(file, at + "ffn_up.weight"),
        down: _weights(file, at + "ffn_down.weight"),
        answered: Array.new(room * groups * part, 0),
        carried: Array.new(room * groups * part, 0)
    )
    )
  end
  pieces = _weights(file, "token_embd.weight")
  # Small models use one table for both ways.
  out = pieces
  out = _weights(file, "output.weight") if file.tables.has_key("output.weight")
  Model.new(
    width: file.int("qwen3.embedding_length"),
    heads: file.int("qwen3.attention.head_count"),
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
    seen: 0
  )
end
