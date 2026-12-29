# How wrong the model is on some pieces of text, and what each weight does to that.
import "learn.zs"
import "look.zs"
import "model.zs"
import "tables.zs"

# How many pieces of text a step looks at.
const PIECES = 8
const ROWS = PIECES * SEEN

# What a layer computed, which the way back needs.
struct Kept
  before: Float32[]
  asked: Float32[]
  answers: Float32[]
  carried: Float32[]
  looked: Float32[]
  chances: Float32[]
  middle: Float32[]
  inner: Float32[]
  bent: Float32[]
end

def _zeros(n: Int) -> Float32[]
  Array.new(n, 0)
end

# Each row of `x`, made to have a mean square of 1.
def _level(x: Float32[]) -> Float32[]
  out = _zeros(x.length)
  parallel for i in 0...x.length / WIDTH
    size = 0.0
    for j in 0...WIDTH
      size += (x[i * WIDTH + j] * x[i * WIDTH + j]).to_f
    end
    by = (1.0 / (size / WIDTH + 0.00001).sqrt).to_f32
    for j in 0...WIDTH
      out[i * WIDTH + j] = x[i * WIDTH + j] * by
    end
  end
  out
end

# The way back through it: adds to `out` what `x` did, from what `y`, its result,
# did.
def _level_back(out: Float32[], x: Float32[], y: Float32[], did: Float32[])
  parallel for i in 0...x.length / WIDTH
    size = 0.0
    same = 0.0
    for j in 0...WIDTH
      size += (x[i * WIDTH + j] * x[i * WIDTH + j]).to_f
      same += (y[i * WIDTH + j] * did[i * WIDTH + j]).to_f
    end
    by = (1.0 / (size / WIDTH + 0.00001).sqrt).to_f32
    along = (same / WIDTH).to_f32
    for j in 0...WIDTH
      out[i * WIDTH + j] += by * (did[i * WIDTH + j] - y[i * WIDTH + j] * along)
    end
  end
end

# Each character looks at those before it, and takes something from each.
def _look(asked: Float32[], answers: Float32[], carried: Float32[], chances: Float32[]) -> Float32[]
  out = _zeros(ROWS * WIDTH)
  parallel for piece in 0...PIECES
    at = piece * SEEN * WIDTH
    mine = _zeros(SEEN * WIDTH)
    keys = turned(answers.slice(at, at + SEEN * WIDTH), WIDTH)
    row = _zeros(SEEN)
    for h in 0...HEADS
      for t in 0...SEEN
        from = t * WIDTH + h * PART
        scores(row, asked, at + from, keys, h, t + 1)
        chances_of(row, t + 1)
        mix(mine, from, row, 0, 1, carried, at + h * PART, t + 1)
        for u in 0...SEEN
          chances[((piece * HEADS + h) * SEEN + t) * SEEN + u] = row[u]
        end
      end
    end
    for i in 0...SEEN * WIDTH
      out[piece * SEEN * WIDTH + i] = mine[i]
    end
  end
  out
end

# The way back through `_look`: what the three tables did, from what its result
# did.
def _look_back(kept: Kept, did: Float32[], asked: Float32[], answers: Float32[], carried: Float32[])
  parallel for piece in 0...PIECES
    at = piece * SEEN * WIDTH
    d_asked = _zeros(SEEN * WIDTH)
    d_answers = _zeros(SEEN * WIDTH)
    d_carried = _zeros(SEEN * WIDTH)
    values = turned(kept.carried.slice(at, at + SEEN * WIDTH), WIDTH)
    row = _zeros(SEEN)
    all = _zeros(SEEN * SEEN)
    for h in 0...HEADS
      part = at + h * PART
      looks = kept.chances.slice(((piece * HEADS) + h) * SEEN * SEEN, ((piece * HEADS) + h + 1) * SEEN * SEEN)
      for t in 0...SEEN
        from = t * WIDTH + h * PART
        scores(row, did, at + from, values, h, t + 1)
        mean = 0.0
        for u in 0..t
          mean += (looks[t * SEEN + u] * row[u]).to_f
        end
        middle = mean.to_f32
        for u in 0..t
          all[t * SEEN + u] = looks[t * SEEN + u] * (row[u] - middle)
        end
        mix(d_asked, from, all, t * SEEN, 1, kept.answers, part, t + 1)
      end
      # What each character did to those that come after it.
      for u in 0...SEEN
        to = u * WIDTH + h * PART
        mix(d_carried, to, looks, u * SEEN + u, SEEN, did, part + u * WIDTH, SEEN - u)
        mix(d_answers, to, all, u * SEEN + u, SEEN, kept.asked, part + u * WIDTH, SEEN - u)
      end
    end
    for i in 0...SEEN * WIDTH
      asked[piece * SEEN * WIDTH + i] = d_asked[i]
    end
    for i in 0...SEEN * WIDTH
      answers[piece * SEEN * WIDTH + i] = d_answers[i]
    end
    for i in 0...SEEN * WIDTH
      carried[piece * SEEN * WIDTH + i] = d_carried[i]
    end
  end
end

def _add_all(to: Float32[], from: Float32[])
  parallel for i in 0...to.length
    to[i] += from[i]
  end
end

# The error of the model on `PIECES` pieces of text that start at `starts`, and
# in `did`, what each weight did to it.
def error_on(model: Model, text: Byte[], starts: Int[], did: Float32[][]) -> Float
  x = _zeros(ROWS * WIDTH)
  for i in 0...ROWS
    letter = text[starts[i / SEEN] + i % SEEN] * WIDTH
    place = i % SEEN * WIDTH
    for j in 0...WIDTH
      x[i * WIDTH + j] = model.letters[letter + j] + model.places[place + j]
    end
  end
  let layers: Kept[] = []
  let entered: Float32[][] = []
  for l in 0...LAYERS
    entered.push(x.slice(0))
    before = _level(x)
    asked = _zeros(ROWS * WIDTH)
    answers = _zeros(ROWS * WIDTH)
    carried = _zeros(ROWS * WIDTH)
    product(asked, before, model.of(l, 0), WIDTH, WIDTH)
    product(answers, before, model.of(l, 1), WIDTH, WIDTH)
    product(carried, before, model.of(l, 2), WIDTH, WIDTH)
    chances = _zeros(PIECES * HEADS * SEEN * SEEN)
    looked = _look(asked, answers, carried, chances)
    more = _zeros(ROWS * WIDTH)
    product(more, looked, model.of(l, 3), WIDTH, WIDTH)
    _add_all(x, more)
    entered.push(x.slice(0))
    middle = _level(x)
    inner = _zeros(ROWS * INNER)
    product(inner, middle, model.of(l, 4), WIDTH, INNER)
    bent = _zeros(ROWS * INNER)
    parallel for i in 0...bent.length
      up = [inner[i], 0].max
      bent[i] = up * up
    end
    product(more, bent, model.of(l, 5), INNER, WIDTH)
    _add_all(x, more)
    layers.push(Kept.new(before, asked, answers, carried, looked, chances, middle, inner, bent))
  end
  last = _level(x)
  ends = _zeros(ROWS * LETTERS)
  product(ends, last, model.out, WIDTH, LETTERS)

  # From scores to chances, and what each score did to the error.
  error = 0.0
  parallel for i in 0...ROWS
    best = ends[i * LETTERS]
    for j in 0...LETTERS
      best = [best, ends[i * LETTERS + j]].max
    end
    sum = 0.0
    for j in 0...LETTERS
      p = Math.exp(ends[i * LETTERS + j] - best)
      ends[i * LETTERS + j] = p
      sum += p.to_f
    end
    next_one = text[starts[i / SEEN] + i % SEEN + 1]
    for j in 0...LETTERS
      p = ends[i * LETTERS + j].to_f / sum
      error -= Math.log(p + 0.000000001) if j == next_one
      p -= 1.0 if j == next_one
      ends[i * LETTERS + j] = (p / ROWS).to_f32
    end
  end

  # The way back.
  add_columns(did[2 + LAYERS * 6], last, ends, WIDTH, LETTERS)
  d_last = _zeros(ROWS * WIDTH)
  product(d_last, ends, turned(model.out, LETTERS), LETTERS, WIDTH)
  d = _zeros(ROWS * WIDTH)
  _level_back(d, x, last, d_last)
  for back in 0...LAYERS
    l = LAYERS - 1 - back
    kept = layers[l]
    at = 2 + l * 6
    d_bent = _zeros(ROWS * INNER)
    add_columns(did[at + 5], kept.bent, d, INNER, WIDTH)
    product(d_bent, d, turned(model.of(l, 5), WIDTH), WIDTH, INNER)
    parallel for i in 0...d_bent.length
      d_bent[i] = d_bent[i] * 2.0 * [kept.inner[i], 0].max
    end
    add_columns(did[at + 4], kept.middle, d_bent, WIDTH, INNER)
    d_middle = _zeros(ROWS * WIDTH)
    product(d_middle, d_bent, turned(model.of(l, 4), INNER), INNER, WIDTH)
    _level_back(d, entered[l * 2 + 1], kept.middle, d_middle)

    d_looked = _zeros(ROWS * WIDTH)
    add_columns(did[at + 3], kept.looked, d, WIDTH, WIDTH)
    product(d_looked, d, turned(model.of(l, 3), WIDTH), WIDTH, WIDTH)
    d_asked = _zeros(ROWS * WIDTH)
    d_answers = _zeros(ROWS * WIDTH)
    d_carried = _zeros(ROWS * WIDTH)
    _look_back(kept, d_looked, d_asked, d_answers, d_carried)
    d_before = _zeros(ROWS * WIDTH)
    more = _zeros(ROWS * WIDTH)
    add_columns(did[at], kept.before, d_asked, WIDTH, WIDTH)
    product(d_before, d_asked, turned(model.of(l, 0), WIDTH), WIDTH, WIDTH)
    add_columns(did[at + 1], kept.before, d_answers, WIDTH, WIDTH)
    product(more, d_answers, turned(model.of(l, 1), WIDTH), WIDTH, WIDTH)
    _add_all(d_before, more)
    add_columns(did[at + 2], kept.before, d_carried, WIDTH, WIDTH)
    product(more, d_carried, turned(model.of(l, 2), WIDTH), WIDTH, WIDTH)
    _add_all(d_before, more)
    _level_back(d, entered[l * 2], kept.before, d_before)
  end
  for i in 0...ROWS
    letter = text[starts[i / SEEN] + i % SEEN] * WIDTH
    place = i % SEEN * WIDTH
    for j in 0...WIDTH
      did[0][letter + j] += d[i * WIDTH + j]
      did[1][place + j] += d[i * WIDTH + j]
    end
  end
  error / ROWS
end

# Where the pieces of text of a step start.
def places_in(text: Byte[]) -> Int[]
  let out: Int[] = []
  for i in 0...PIECES
    out.push((Math.random * (text.length - SEEN - 1)).to_i)
  end
  out
end

# Moves some weights a little, and looks at the error.
test("the way back says what each weight does to the error") do
  text = "One day Zeus threw a bolt of lightning at the sea, and the sea learned to write. ".bytes
  while text.length < 2000
    for i in 0...text.length
      text.push(((text[i] * 7 + i) % 95 + 32).to_byte)
    end
  end
  model = fresh()
  for table in model.tables
    for i in 0...table.length
      table[i] += ((Math.random - 0.5) * 0.05).to_f32
    end
  end
  starts = places_in(text)
  did = empty()
  error_on(model, text, starts, did)
  for t in 0...did.length
    # The weight that matters most in its table.
    at = 0
    for i in 0...did[t].length
      at = i if did[t][i].abs > did[t][at].abs
    end
    was = model.tables[t][at]
    let little: Float32 = 0.01
    model.tables[t][at] = was + little
    more = error_on(model, text, starts, empty())
    model.tables[t][at] = was - little
    less = error_on(model, text, starts, empty())
    model.tables[t][at] = was
    slope = (more - less) / 0.02
    print(t, did[t][at], slope.round(6))
    assert((slope - did[t][at]).abs < 0.03 * slope.abs + 0.0001)
  end
end
