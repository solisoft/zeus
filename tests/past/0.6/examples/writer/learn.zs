# The steps that make the error smaller (Adam): each weight moves by its own
# amount, which depends on how its error changed over the last steps.
import "model.zs"

struct Steps
  slope: Float32[][]
  spread: Float32[][]
  done: Int

  # One step of size `rate`. `did` is what each weight did to the error, and is
  # ready for the next step after it.
  def move(model: Model, did: Float32[][], rate: Float)
    @done += 1
    a = 1.0 - 0.9.pow(@done)
    b = 1.0 - 0.99.pow(@done)
    by = (rate / a).to_f32
    level = (1.0 / b).to_f32
    for t in 0...did.length
      _move(model.tables[t], did[t], @slope[t], @spread[t], by, level)
    end
  end
end

def _move(weights: Float32[], did: Float32[], slope: Float32[], spread: Float32[], by: Float32, level: Float32)
  parallel for i in 0...weights.length
    d = did[i]
    slope[i] = slope[i] * 0.9 + d * 0.1
    spread[i] = spread[i] * 0.99 + d * d * 0.01
    weights[i] -= by * slope[i] / ((spread[i] * level).sqrt + 0.00000001)
    did[i] = 0
  end
end

def steps_for(model: Model) -> Steps
  Steps.new(slope: empty(), spread: empty(), done: 0)
end

# Tables like those of the model, full of zeros.
def empty -> Float32[][]
  sizes().map { |s| Array.new(s[0] * s[1], 0.0).map { |x| x.to_f32 } }
end

# A model that knows nothing. The tables that end a layer start at 0, so that at
# first a layer changes nothing.
def fresh -> Model
  tables = empty()
  for t in 0...tables.length
    ends = t >= 2 and t < 2 + LAYERS * 6 and ((t - 2) % 6 == 3 or (t - 2) % 6 == 5)
    size = 1.0 / WIDTH.to_f.sqrt
    size = 0.0 if ends
    size = 0.02 if t < 2 or t == tables.length - 1
    for i in 0...tables[t].length
      # Close to a bell curve.
      x = Math.random + Math.random + Math.random + Math.random - 2.0
      tables[t][i] = (x * 1.7 * size).to_f32
    end
  end
  Model.new(tables: tables)
end
