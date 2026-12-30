# What a machine computes when several of them train the same model. A program in C,
# `cluster_worker.c`, carries the gradients between them.
#
# The weights and the state of AdamW stay from one call to the next. Each call makes
# its own tape, which goes away when it returns.
import "mlp.zs"
import "optim.zs"
import "tensor.zs"

keep model = new_mlp()
keep opt = adamw_for(model.weights, 0.05, 0.0)

export def param_count -> Int
  total = 0
  for w in model.weights
    total += w.length
  end
  total
end

# The gradients of `count` examples, one after the other in `gradients`, and the loss.
export def step_grads(x: Float32[], y: Float32[], count: Int, gradients: Float32[]) -> Float
  tape = new_tape()
  loss = tape.mse_loss(model.predict(tape, tape.value(count, 2, x)), tape.value(count, 1, y))
  tape.backward(loss)
  at = 0
  for p in tape.params
    for g in tape.nodes[p].grad
      gradients[at] = g
      at += 1
    end
  end
  assert(at == gradients.length)
  tape.item(loss)
end

# One step with the gradients of all the machines. Each machine does the same, so
# their weights stay equal.
export def apply_grads(gradients: Float32[], steps: Int)
  tape = new_tape()
  model.predict(tape, tape.value(1, 2, [0.0, 0.0]))
  at = 0
  for p in tape.params
    grad = tape.nodes[p].grad
    for i in 0...grad.length
      grad[i] = gradients[at]
      at += 1
    end
  end
  assert(at == gradients.length)
  opt.lr = cosine_lr(opt.done, steps, 0.05, 0.005, 20)
  clip_grad_norm(tape, 5.0)
  opt.step(tape)
end

# What the model answers for `count` examples.
export def predict(x: Float32[], count: Int, answers: Float32[])
  tape = new_tape()
  y = model.predict(tape, tape.value(count, 2, x))
  for i in 0...count
    answers[i] = tape.nodes[y].data[i]
  end
end
