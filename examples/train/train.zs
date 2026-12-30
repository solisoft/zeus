# End-to-end training example in pure Zeus:
# Trains a 2-layer MLP on XOR using Tape (autograd), AdamW, cosine LR schedule,
# gradient clipping, and DataLoader.
#
#   zeus run examples/train/train.zs
import "data.zs"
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

# Define model parameters on the tape.
tape = new_tape()
w1 = tape.param(2, 8, rand_weights(2, 8, 11))
b1 = tape.param(1, 8, Array.new(8, 0))
w2 = tape.param(8, 1, rand_weights(8, 1, 29))
b2 = tape.param(1, 1, Array.new(1, 0))
mark = tape.mark

opt = adamw_for(tape, 0.05, 0.0)
epochs = 400

for epoch in 0...epochs
  loader.reset
  opt.lr = cosine_lr(epoch, epochs, 0.05, 0.005, 20)
  while loader.has_next
    batch = loader.next_batch
    tape.zero_grad
    x = tape.value(batch.size, 2, batch.x)
    y = tape.value(batch.size, 1, batch.y)
    h = tape.tanh_op(tape.add_bias(tape.matmul(x, w1), b1))
    pred = tape.add_bias(tape.matmul(h, w2), b2)
    loss = tape.mse_loss(pred, y)
    tape.backward(loss)
    clip_grad_norm(tape, 5.0)
    opt.step(tape)
    if epoch % 100 == 0 or epoch == epochs - 1
      print("epoch #{epoch}: loss = #{tape.item(loss).round(5)}, lr = #{opt.lr.round(4)}")
    end
    tape.reset_to(mark)
  end
end

# Evaluate on the 4 XOR inputs.
x_eval = tape.value(4, 2, xs)
h_eval = tape.tanh_op(tape.add_bias(tape.matmul(x_eval, w1), b1))
pred_eval = tape.add_bias(tape.matmul(h_eval, w2), b2)
print("Predictions:")
for i in 0...4
  p = tape.nodes[pred_eval].data[i].to_f
  print("  #{xs[i * 2]} xor #{xs[i * 2 + 1]} -> #{p.round(4)} (expected #{ys[i]})")
end
