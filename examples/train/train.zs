# End-to-end training example in pure Zeus:
# Trains a 2-layer MLP on XOR using Tape (autograd), AdamW, cosine LR schedule,
# gradient clipping, and DataLoader.
#
#   zeus run examples/train/train.zs
import "data.zs"
import "mlp.zs"
import "optim.zs"
import "tensor.zs"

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
