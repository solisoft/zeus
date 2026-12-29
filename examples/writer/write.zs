# Lets the model write:
#
#   zeus run examples/writer/write.zs --native WEIGHTS.bin "## How" 500 0.7
#
# With 0 in place of 0.7 it always takes the likeliest character.
import "look.zs"
import "model.zs"

# What the model remembers of the characters it has read: for each layer, the
# answers as columns, as `scores` wants them, and what they carry, as rows.
struct Memory
  answers: Float32[][]
  carried: Float32[][]
  count: Int

  # Reads one character, and gives a score to each of those that could follow.
  def read(model: Model, letter: Int) -> Float32[]
    t = @count
    assert(t < SEEN)
    @count += 1
    x = _zeros(WIDTH)
    for j in 0...WIDTH
      x[j] = model.letters[letter * WIDTH + j] + model.places[t * WIDTH + j]
    end
    row = _zeros(SEEN)
    for l in 0...LAYERS
      before = _level(x)
      asked = _through(before, model.of(l, 0), WIDTH)
      answers = _through(before, model.of(l, 1), WIDTH)
      carried = _through(before, model.of(l, 2), WIDTH)
      for j in 0...WIDTH
        @answers[l][j * SEEN + t] = answers[j]
        @carried[l][t * WIDTH + j] = carried[j]
      end
      looked = _zeros(WIDTH)
      for h in 0...HEADS
        scores(row, asked, h * PART, @answers[l], h, t + 1)
        chances_of(row, t + 1)
        mix(looked, h * PART, row, 0, 1, @carried[l], h * PART, t + 1)
      end
      _add(x, _through(looked, model.of(l, 3), WIDTH))
      inner = _through(_level(x), model.of(l, 4), INNER)
      for i in 0...INNER
        up = [inner[i], 0].max
        inner[i] = up * up
      end
      _add(x, _through(inner, model.of(l, 5), WIDTH))
    end
    _through(_level(x), model.out, LETTERS)
  end
end

def _zeros(n: Int) -> Float32[]
  Array.new(n, 0)
end

def nothing -> Memory
  memory = Memory.new(answers: [], carried: [], count: 0)
  for l in 0...LAYERS
    memory.answers.push(_zeros(WIDTH * SEEN))
    memory.carried.push(_zeros(SEEN * WIDTH))
  end
  memory
end

# The row `x` times the table `b`, which has rows of `m` numbers. Four rows of
# the table at a time, in the order in which the memory has them.
def _through(x: Float32[], b: Float32[], m: Int) -> Float32[]
  out = _zeros(m)
  for four in 0...x.length / 4
    r = four * 4
    x0 = x[r]
    x1 = x[r + 1]
    x2 = x[r + 2]
    x3 = x[r + 3]
    at = r * m
    for j in 0...m
      out[j] += b[at + j] * x0 + b[at + m + j] * x1 + b[at + 2 * m + j] * x2 + b[at + 3 * m + j] * x3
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

# Draws a character: the best ones more often than the others, and always the
# best one when `heat` is 0.
def draw(scores: Float32[], heat: Float32) -> Int
  if heat == 0
    best = 0
    for i in 1...scores.length
      best = i if scores[i] > scores[best]
    end
    return best
  end
  row = scores.map { |s| s / heat }
  chances_of(row, row.length)
  left = Math.random
  for i in 0...row.length
    left -= row[i].to_f
    return i if left < 0
  end
  0
end

# `text`, and `count` characters after it.
def continued(model: Model, text: String, count: Int, heat: Float32) -> String
  all = letters_of(text)
  let next_scores: Float32[] = Array.new(LETTERS, 0)
  memory = nothing()
  # The last characters that are not read yet.
  new = [all.length, SEEN / 2].min
  for i in 0...count
    arena
      # A full memory starts again from the last half of the text.
      if memory.count + new > SEEN
        memory.count = 0
        new = SEEN / 2
      end
      for k in all.length - new...all.length
        found = memory.read(model, all[k].to_i)
        for j in 0...LETTERS
          next_scores[j] = found[j]
        end
      end
      new = 1
    end
    all.push(draw(next_scores, heat).to_byte)
  end
  all.to_s
end

if System.argv.length == 4
  model = open_model(System.argv[0])
  count = int(System.argv[2])
  start = clock()
  print(continued(model, System.argv[1], count, float(System.argv[3]).to_f32))
  print("#{(count / (clock() - start)).round} characters in a second")
end
