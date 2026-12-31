# End-to-end training example in pure Zeus:
# Trains a 2-layer MLP on XOR using Tape (autograd), AdamW, cosine LR schedule,
# gradient clipping, and DataLoader.
#
#   zeus run examples/train/train.zs
import "data.zs"
import "optim.zs"
import "tensor.zs"

# A network of two layers.
const HIDDEN = 8

struct Mlp
  w1: Float32[]
  b1: Float32[]
  w2: Float32[]
  b2: Float32[]

  # In the order in which `predict` gives them to a tape.
  def weights -> Float32[][]
    [@w1, @b1, @w2, @b2]
  end

  # From [count, 2] to [count, 1].
  def predict(tape: Tape, x: Int) -> Int
    w1 = tape.param(2, HIDDEN, @w1)
    b1 = tape.param(1, HIDDEN, @b1)
    w2 = tape.param(HIDDEN, 1, @w2)
    b2 = tape.param(1, 1, @b2)
    h = tape.tanh_op(tape.add_bias(tape.matmul(x, w1), b1))
    tape.add_bias(tape.matmul(h, w2), b2)
  end
end

def new_mlp -> Mlp
  Mlp.new(
    w1: rand_weights(2, HIDDEN, 11),
    b1: Array.new(HIDDEN, 0),
    w2: rand_weights(HIDDEN, 1, 29),
    b2: Array.new(1, 0)
  )
end

# Build XOR dataset: 4 samples repeated so batches are meaningful.
let xs: Float32[] = [
  0.0, 0.0,
  0.0, 1.0,
  1.0, 0.0,
  1.0, 1.0
]
let ys: Float32[] = [0.0, 1.0, 1.0, 0.0]

loader = new_dataloader(xs, ys, 2, 1, 4, true, 1234)

model = new_mlp()
opt = adamw_for(model.weights, 0.05, 0.0)
epochs = 400

for epoch in 0...epochs
  loader.reset
  opt.lr = cosine_lr(epoch, epochs, 0.05, 0.005, 20)
  while loader.has_next
    arena
      batch = loader.next_batch
      tape = new_tape()
      pred = model.predict(tape, tape.value(batch.size, 2, batch.x))
      loss = tape.mse_loss(pred, tape.value(batch.size, 1, batch.y))
      tape.backward(loss)
      clip_grad_norm(tape, 5.0)
      opt.step(tape)
      if epoch % 100 == 0 or epoch == epochs - 1
        print("epoch #{epoch}: loss = #{tape.item(loss).round(5)}, lr = #{opt.lr.round(4)}")
      end
    end
  end
end

# Evaluate on the 4 XOR inputs.
tape = new_tape()
pred = model.predict(tape, tape.value(4, 2, xs))
print("Predictions:")
for i in 0...4
  p = tape.nodes[pred].data[i].to_f
  print("  #{xs[i * 2]} xor #{xs[i * 2 + 1]} -> #{p.round(4)} (expected #{ys[i]})")
end
