# What each machine computes when several of them train the same Transformer. A
# program in C, `worker.c`, carries the numbers between them.
#
# The text and the training stay from one call to the next. What a call makes goes
# away when it returns.
import "../transformer.zs"
import "training.zs"

keep text: Byte[] = []
keep training = new_training()

# Takes the text to learn from, and gives the number of weights.
export def open(path: String) -> Int
  bytes = File.read(path).bytes
  throw "#{path} has #{bytes.length} bytes, and this model takes #{SEQ + 1} or more" if bytes.length <= SEQ
  text.clear
  for b in bytes
    text.push(b)
  end
  training.count
end

# A number that says whether two machines have the same text.
export def text_mark -> Int
  mark = text.length
  for b in text
    mark = (mark * 31 + b.to_i) % 2147483647
  end
  mark
end

# See `Training`.
export def step_grads(me: Int, machines: Int, gradients: Float32[]) -> Float
  training.step_grads(text, me, machines, gradients)
end

# Gives how many steps are done. Each machine does the same, so their weights stay
# equal.
export def apply_grads(gradients: Float32[], steps: Int) -> Int
  training.apply_grads(gradients, steps)
  training.done
end

export def give(state: Float32[])
  training.give(state)
end

export def take(state: Float32[]) -> Int
  training.take(state)
  training.done
end

export def save(path: String)
  training.save(path)
end

# Goes on from the file of `save`, if there is one.
export def load(path: String)
  training.load(path) if File.exists(path)
end

# What the model writes after `start`.
export def write(start: String, count: Int) -> String
  throw "the model needs a text to start from" if start == ""
  training.model.write(start, count)
end
