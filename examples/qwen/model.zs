# The model itself, on the cores: a transformer of the Qwen3 family. It takes one
# piece of text at a time, and keeps what the next ones need of it.
import "gguf.zs"

# A table of weights in 8 bits, with a scale for each 32 of them.
struct Weights
  rows: Int
  columns: Int
  small: Int8[]
  scales: Float32[]

  # `out` = this table times `x`.
  def times(out: Float32[], x: Float32[])
    columns = @columns
    small = @small
    scales = @scales
    blocks = columns / 32
    assert(x.length == columns and out.length == @rows)
    let near: Int8[] = Array.new(columns, 0)
    let steps: Float32[] = Array.new(blocks, 0)
    _shrink(x, near, steps)
    parallel for row in 0...out.length
      out[row] = _dot(small, scales, row * blocks, near, steps)
    end
  end

  # One row, as it was before it was made small.
  def row(n: Int) -> Float32[]
    let out: Float32[] = Array.new(@columns, 0)
    for i in 0...@columns
      at = n * @columns + i
      out[i] = @small[at] * @scales[at / 32]
    end
    out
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

def _dot(small: Int8[], scales: Float32[], from: Int, near: Int8[], steps: Float32[]) -> Float32
  let sum: Float32 = 0
  for b in 0...steps.length
    at = (from + b) * 32
    part = 0
    for i in 0...32
      part += small[at + i] * near[b * 32 + i]
    end
    sum += part.to_f32 * scales[from + b] * steps[b]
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
  # How fast each pair of a head turns with the place.
  turns: Float32[]
  pieces: Weights
  layers: Layer[]
  last: Float32[]
  out: Weights
  room: Int
  seen: Int

  # What the model makes of one more piece.
  def read(piece: Int) -> Float32[]
    assert(@seen < @room, "the text is longer than #{@room} pieces")
    x = @pieces.row(piece)
    for layer in @layers
      _add(x, @_look(layer, _level(x, layer.before, @small)))
      _add(x, @_think(layer, _level(x, layer.middle, @small)))
    end
    @seen += 1
    _level(x, @last, @small)
  end

  # What a whole text means, as a vector of length 1.
  def vector(ids: Int[]) -> Float32[]
    @seen = 0
    let last: Float32[] = []
    for id in ids
      last = @read(id)
    end
    by = 1 / last.dot(last).to_f32.sqrt
    last.map { |x| x * by }
  end

  # How likely each piece is to come next.
  def scores(x: Float32[]) -> Float32[]
    let out: Float32[] = Array.new(@out.rows, 0)
    @out.times(out, x)
    out
  end

  # What the piece takes from those before it, and from itself.
  def _look(layer: Layer, x: Float32[]) -> Float32[]
    part = @part
    let asked: Float32[] = Array.new(@heads * part, 0)
    let answer: Float32[] = Array.new(@groups * part, 0)
    let carry: Float32[] = Array.new(@groups * part, 0)
    layer.asks.times(asked, x)
    layer.answers.times(answer, x)
    layer.carries.times(carry, x)
    for h in 0...@heads
      _level_and_turn(asked, h * part, layer.asks_level, @small, @turns, @seen)
    end
    for g in 0...@groups
      _level_and_turn(answer, g * part, layer.answers_level, @small, @turns, @seen)
    end
    answered = layer.answered
    carried = layer.carried
    size = @groups * part
    for i in 0...size
      answered[@seen * size + i] = answer[i]
      carried[@seen * size + i] = carry[i]
    end

    let taken: Float32[] = Array.new(@heads * part, 0)
    count = @seen + 1
    shared = @heads / @groups
    parallel for h in 0...@heads
      at = h / shared * part
      let row: Float32[] = Array.new(count, 0)
      for u in 0...count
        row[u] = _match(asked, h * part, answered, u * size + at, part)
      end
      _chances(row, 1 / part.to_f32.sqrt)
      let mine: Float32[] = Array.new(part, 0)
      for u in 0...count
        by = row[u]
        for i in 0...part
          mine[i] += by * carried[u * size + at + i]
        end
      end
      for i in 0...part
        taken[h * part + i] = mine[i]
      end
    end
    let out: Float32[] = Array.new(@width, 0)
    layer.joins.times(out, taken)
    out
  end

  def _think(layer: Layer, x: Float32[]) -> Float32[]
    let gate: Float32[] = Array.new(layer.gate.rows, 0)
    let up: Float32[] = Array.new(layer.gate.rows, 0)
    layer.gate.times(gate, x)
    layer.up.times(up, x)
    for i in 0...up.length
      up[i] *= gate[i] / (1 + Math.exp(-gate[i]))
    end
    let out: Float32[] = Array.new(@width, 0)
    layer.down.times(out, up)
    out
  end
end

def _add(x: Float32[], y: Float32[])
  for i in 0...x.length
    x[i] += y[i]
  end
end

# The row with a mean square of 1, then as much of each number as `by` says.
def _level(x: Float32[], by: Float32[], small: Float32) -> Float32[]
  scale = 1 / (x.dot(x).to_f32 / x.length + small).sqrt
  let out: Float32[] = Array.new(x.length, 0)
  for i in 0...x.length
    out[i] = x[i] * scale * by[i]
  end
  out
end

# One head, made level, then turned by the place of its piece.
def _level_and_turn(x: Float32[], at: Int, by: Float32[], small: Float32, turns: Float32[], place: Int)
  part = by.length
  let sum: Float32 = 0
  for i in 0...part
    sum += x[at + i] * x[at + i]
  end
  scale = 1 / (sum / part + small).sqrt
  for i in 0...part
    x[at + i] *= scale * by[i]
  end
  half = part / 2
  for i in 0...half
    angle = turns[i] * place
    c = Math.cos(angle)
    s = Math.sin(angle)
    a = x[at + i]
    b = x[at + half + i]
    x[at + i] = a * c - b * s
    x[at + half + i] = a * s + b * c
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
  let turns: Float32[] = []
  for i in 0...part / 2
    turns.push((1.0 / base.pow(2.0 * i / part)).to_f32)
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
    turns: turns,
    pieces: pieces,
    layers: layers,
    last: file.floats("output_norm.weight"),
    out: out,
    room: room,
    seen: 0
  )
end
