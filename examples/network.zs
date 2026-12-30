# A neural network that learns a picture, as the page of demos shows it:
# zeus build examples/network.zs --wasm
#
# It gets the place of a pixel, as 64 waves, and answers its colour. Two layers of
# 64 neurons are between the two. Each step looks at 256 pixels chosen by chance,
# and moves every weight a little to where the error is smaller.
const INPUTS = 64
const HIDDEN = 64
const COLORS = 3
const PIXELS = 256

extern def sin(x: Float) -> Float
extern def cos(x: Float) -> Float

# Where the weights of the three layers start in `net`. After the weights of a
# layer come its biases, one for each output.
const SECOND = (INPUTS + 1) * HIDDEN
const THIRD = SECOND + (HIDDEN + 1) * HIDDEN
const WEIGHTS = THIRD + (HIDDEN + 1) * COLORS

# The waves of every pixel, 64 numbers for each one.
export def places(width: Int, height: Int) -> Float32[]
  seed = 7
  let along: Float[] = []
  let down: Float[] = []
  for k in 0...INPUTS / 2
    seed = _next(seed)
    a = _chance(seed)
    seed = _next(seed)
    b = _chance(seed)
    # Few turns for the first ones, more and more for the others.
    turns = 1.0 + 22.0 * k.to_f / (INPUTS / 2).to_f
    along.push(a * turns * 3.14159265)
    down.push(b * turns * 3.14159265)
  end
  let waves: Float32[] = Array.new(width * height * INPUTS, 0)
  for y in 0...height
    for x in 0...width
      at = (y * width + x) * INPUTS
      for k in 0...INPUTS / 2
        angle = along[k] * x.to_f / width.to_f + down[k] * y.to_f / width.to_f
        waves[at + k * 2] = sin(angle).to_f32
        waves[at + k * 2 + 1] = cos(angle).to_f32
      end
    end
  end
  waves
end

# A network that knows nothing.
export def fresh(seed: Int) -> Float32[]
  let net: Float32[] = Array.new(WEIGHTS, 0)
  now = seed
  for i in 0...WEIGHTS
    now = _next(now)
    net[i] = (_chance(now) * 0.17).to_f32
  end
  net
end

# `count` steps, the first one being number `done`. `slope` and `spread` remember
# how each weight moved. Gives the error of the last step.
export def learn(
  net: Float32[], slope: Float32[], spread: Float32[],
  waves: Float32[], picture: Byte[], done: Int, count: Int
) -> Float
  assert(net.length == WEIGHTS and slope.length == WEIGHTS and spread.length == WEIGHTS)
  assert(picture.length > 0 and waves.length == picture.length / 4 * INPUTS)
  let input: Float32[] = Array.new(PIXELS * INPUTS, 0)
  let first: Float32[] = Array.new(PIXELS * HIDDEN, 0)
  let second: Float32[] = Array.new(PIXELS * HIDDEN, 0)
  let colors: Float32[] = Array.new(PIXELS * COLORS, 0)
  let back: Float32[] = Array.new(PIXELS * HIDDEN, 0)
  let back_again: Float32[] = Array.new(PIXELS * HIDDEN, 0)
  let turned: Float32[] = Array.new(HIDDEN * HIDDEN, 0)
  let change: Float32[] = Array.new(WEIGHTS, 0)
  error = 0.0
  seed = done * 7919 % 2147483647 + 1
  for step in done...done + count
    let chosen: Int[] = []
    for b in 0...PIXELS
      seed = _next(seed)
      chosen.push(seed % (picture.length / 4))
      _copy(waves, chosen[b] * INPUTS, input, b * INPUTS, INPUTS)
    end
    _layer(net, 0, input, first, INPUTS, HIDDEN, PIXELS)
    _bend(first)
    _layer(net, SECOND, first, second, HIDDEN, HIDDEN, PIXELS)
    _bend(second)
    _layer(net, THIRD, second, colors, HIDDEN, COLORS, PIXELS)

    # From the answers back to the first layer: what each number did to the error.
    error = 0.0
    for b in 0...PIXELS
      for c in 0...COLORS
        wrong = colors[b * COLORS + c] - picture[chosen[b] * 4 + c].to_i.to_f32 / 255.0
        error += (wrong * wrong).to_f
        colors[b * COLORS + c] = wrong * 2.0 / 256.0
      end
    end
    for i in 0...WEIGHTS
      change[i] = 0
    end
    _blame(change, THIRD, second, colors, HIDDEN, COLORS)
    _through(net, THIRD, turned, colors, back, HIDDEN, COLORS, second)
    _blame(change, SECOND, first, back, HIDDEN, HIDDEN)
    _through(net, SECOND, turned, back, back_again, HIDDEN, HIDDEN, first)
    _blame(change, 0, input, back_again, INPUTS, HIDDEN)
    _move(net, slope, spread, change, step + 1)
  end
  error / (PIXELS * COLORS).to_f
end

# The colour that the network gives to `count` pixels, from number `from` on.
export def paint(net: Float32[], waves: Float32[], pixels: Byte[], from: Int, count: Int)
  assert(net.length == WEIGHTS and waves.length == pixels.length / 4 * INPUTS)
  assert(from >= 0 and count >= 0 and count <= pixels.length / 4 - from)
  let input: Float32[] = Array.new(count * INPUTS, 0)
  let first: Float32[] = Array.new(count * HIDDEN, 0)
  let second: Float32[] = Array.new(count * HIDDEN, 0)
  let colors: Float32[] = Array.new(count * COLORS, 0)
  _copy(waves, from * INPUTS, input, 0, count * INPUTS)
  _layer(net, 0, input, first, INPUTS, HIDDEN, count)
  _bend(first)
  _layer(net, SECOND, first, second, HIDDEN, HIDDEN, count)
  _bend(second)
  _layer(net, THIRD, second, colors, HIDDEN, COLORS, count)
  for i in 0...count
    for c in 0...COLORS
      pixels[(from + i) * 4 + c] = _byte((colors[i * COLORS + c] * 255.0).to_i)
    end
    pixels[(from + i) * 4 + 3] = 255
  end
end

# What a layer answers: for each of its outputs, the sum of the inputs times
# their weights, plus the bias.
def _layer(net: Float32[], from: Int, input: Float32[], output: Float32[], inputs: Int, outputs: Int, count: Int)
  for b in 0...count
    row = b * outputs
    _copy(net, from + inputs * outputs, output, row, outputs)
    for i in 0...inputs
      value = input[b * inputs + i]
      weights = from + i * outputs
      for o in 0...outputs
        output[row + o] = output[row + o] + value * net[weights + o]
      end
    end
  end
end

# A neuron only answers when its sum is positive. That bend is what lets a
# network draw more than straight lines.
def _bend(values: Float32[])
  for i in 0...values.length
    values[i] = 0 if values[i] < 0
  end
end

# What each weight of a layer did to the error, and each bias.
def _blame(change: Float32[], from: Int, input: Float32[], blame: Float32[], inputs: Int, outputs: Int)
  biases = from + inputs * outputs
  for b in 0...PIXELS
    row = b * outputs
    for i in 0...inputs
      value = input[b * inputs + i]
      weights = from + i * outputs
      for o in 0...outputs
        change[weights + o] = change[weights + o] + value * blame[row + o]
      end
    end
    for o in 0...outputs
      change[biases + o] = change[biases + o] + blame[row + o]
    end
  end
end

# What each input of a layer did to the error: nothing for a neuron that was
# silent. `turned` holds the weights in the other order, to read them in a row.
def _through(
  net: Float32[], from: Int, turned: Float32[], blame: Float32[], back: Float32[],
  inputs: Int, outputs: Int, input: Float32[]
)
  for i in 0...inputs
    for o in 0...outputs
      turned[o * inputs + i] = net[from + i * outputs + o]
    end
  end
  for b in 0...PIXELS
    row = b * inputs
    for i in 0...inputs
      back[row + i] = 0
    end
    for o in 0...outputs
      value = blame[b * outputs + o]
      weights = o * inputs
      for i in 0...inputs
        back[row + i] = back[row + i] + value * turned[weights + i]
      end
    end
    for i in 0...inputs
      back[row + i] = 0 if input[row + i] <= 0
    end
  end
end

# The steps get smaller, and each weight has its own: it is larger for one that
# always moves the same way (the Adam method).
def _move(net: Float32[], slope: Float32[], spread: Float32[], change: Float32[], step: Int)
  rate = 0.006 / (1.0 + step.to_f / 700.0)
  a = (1.0 / (1.0 - _power(0.9, step))).to_f32
  b = (1.0 / (1.0 - _power(0.999, step))).to_f32
  let by: Float32 = rate.to_f32
  for i in 0...net.length
    slope[i] = slope[i] * 0.9 + change[i] * 0.1
    spread[i] = spread[i] * 0.999 + change[i] * change[i] * 0.001
    net[i] = net[i] - by * slope[i] * a / ((spread[i] * b).sqrt + 0.0000001)
  end
end

def _power(x: Float, n: Int) -> Float
  result = 1.0
  for i in 0...n
    result = result * x
    return 0.0 if result < 0.000000001
  end
  result
end

def _copy(from: Float32[], start: Int, to: Float32[], at: Int, count: Int)
  for i in 0...count
    to[at + i] = from[start + i]
  end
end

# The next number of a series that looks like chance.
def _next(seed: Int) -> Int
  seed * 16807 % 2147483647
end

# A number of the series, from -1 to 1.
def _chance(seed: Int) -> Float
  seed.to_f / 1073741823.5 - 1.0
end

def _byte(n: Int) -> Byte
  return 0 if n < 0
  return 255 if n > 255

  n.to_byte
end

# Learn the same little striped picture, starting from the same weights.
export def sample() -> Byte[]
  waves = places(20, 12)
  net = fresh(5)
  let slope: Float32[] = Array.new(WEIGHTS, 0)
  let spread: Float32[] = Array.new(WEIGHTS, 0)
  let picture: Byte[] = Array.new(20 * 12 * 4, 0)
  for i in 0...picture.length
    picture[i] = (i % 80 * 3).to_byte
  end
  learn(net, slope, spread, waves, picture, 0, 10)
  paint(net, waves, picture, 0, 240)
  picture
end
