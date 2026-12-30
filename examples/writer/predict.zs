import "look.zs"
import "model.zs"

# Where the tables of the first layer start, and how much a layer takes: in the
# weights, then in the scales.
const FIRST = (LETTERS + SEEN) * WIDTH
const LAYER = (WIDTH * 4 + INNER * 2) * WIDTH
const FIRST_ROW = LETTERS + SEEN
const LAYER_ROWS = WIDTH * 5 + INNER

# The row `x` times a table, which has rows of `m` weights from `from` on, and its
# scales from `row` on.
def _through(x: Float32[], weights: Int8[], from: Int, scales: Float32[], row: Int, m: Int) -> Float32[]
  let out: Float32[] = Array.new(m, 0)
  for four in 0...x.length / 4
    r = four * 4
    x0 = x[r] * scales[row + r]
    x1 = x[r + 1] * scales[row + r + 1]
    x2 = x[r + 2] * scales[row + r + 2]
    x3 = x[r + 3] * scales[row + r + 3]
    a = from + r * m
    b = a + m
    c = b + m
    d = c + m
    for j in 0...m
      out[j] += weights[a + j].to_f32 * x0 + weights[b + j].to_f32 * x1
      out[j] += weights[c + j].to_f32 * x2 + weights[d + j].to_f32 * x3
    end
  end
  out
end

def _level(x: Float32[]) -> Float32[]
  by = (1.0 / (x.dot(x) / WIDTH + 0.00001).sqrt).to_f32
  x.map { |v| v * by }
end

def _add(to: Float32[], from: Float32[])
  for i in 0...to.length
    to[i] += from[i]
  end
end

# Reads the character at place `t`, and gives a score to each of those that could
# follow. `answers` and `carried` are the memory of all the layers.
def _read(weights: Int8[], scales: Float32[], answers: Float32[], carried: Float32[], letter: Int, t: Int) -> Float32[]
  let x: Float32[] = Array.new(WIDTH, 0)
  place = LETTERS + t
  for j in 0...WIDTH
    x[j] = weights[letter * WIDTH + j].to_f32 * scales[letter] + weights[place * WIDTH + j].to_f32 * scales[place]
  end
  let row: Float32[] = Array.new(SEEN, 0)
  for l in 0...LAYERS
    table = FIRST + l * LAYER
    scale = FIRST_ROW + l * LAYER_ROWS
    square = WIDTH * WIDTH
    before = _level(x)
    asked = _through(before, weights, table, scales, scale, WIDTH)
    answer = _through(before, weights, table + square, scales, scale + WIDTH, WIDTH)
    carry = _through(before, weights, table + square * 2, scales, scale + WIDTH * 2, WIDTH)
    first = l * WIDTH * SEEN
    for j in 0...WIDTH
      answers[first + j * SEEN + t] = answer[j]
      carried[first + t * WIDTH + j] = carry[j]
    end
    let looked: Float32[] = Array.new(WIDTH, 0)
    for h in 0...HEADS
      scores(row, asked, h * PART, answers, l * HEADS + h, t + 1)
      chances_of(row, t + 1)
      mix(looked, h * PART, row, 0, 1, carried, first + h * PART, t + 1)
    end
    _add(x, _through(looked, weights, table + square * 3, scales, scale + WIDTH * 3, WIDTH))
    inner = _through(_level(x), weights, table + square * 4, scales, scale + WIDTH * 4, INNER)
    for i in 0...INNER
      up = [inner[i], 0].max
      inner[i] = up * up
    end
    _add(x, _through(inner, weights, table + square * 4 + WIDTH * INNER, scales, scale + WIDTH * 5, WIDTH))
  end
  _through(_level(x), weights, FIRST + LAYERS * LAYER, scales, FIRST_ROW + LAYERS * LAYER_ROWS, LETTERS)
end

# Reads `count` characters of `text` from place `from` on. The first `known` are
# there: after them, it writes each one that it draws. `chances` has a row for each
# character read. Gives the seed for the next call.
def generate(weights: Int8[], scales: Float32[], answers: Float32[], carried: Float32[], text: Byte[], from: Int, known: Int, count: Int, heat: Float32, seed: Int, chances: Float32[]) -> Int
  for t in from...from + count
    arena
      found = _read(weights, scales, answers, carried, text[t].to_i, t)
      if t + 1 >= known
        row = found.map { |s| s / heat }
        chances_of(row, LETTERS)
        for i in 0...LETTERS
          chances[(t - from) * LETTERS + i] = row[i]
        end
        seed = seed * 48271 % 2147483647
        left = seed / 2147483647.0
        letter = 0
        while letter < LETTERS - 1 and left >= row[letter].to_f
          left -= row[letter].to_f
          letter += 1
        end
        text[t + 1] = letter.to_byte
      end
    end
  end
  seed
end

# The probabilities after a single #. Use a fresh cache for every comparison.
def predict(weights: Int8[], scales: Float32[]) -> Float32[]
  assert(weights.length == 1867776 and scales.length == 7488)
  let answers: Float32[] = Array.new(LAYERS * WIDTH * SEEN, 0)
  let carried: Float32[] = Array.new(answers.length, 0)
  let text: Byte[] = [35, 0]
  let chances: Float32[] = Array.new(LETTERS, 0)
  generate(weights, scales, answers, carried, text, 0, 1, 1, 0.55, 1, chances)
  chances
end
