# Zeus worker library for clustered data-parallel training over TCP.
#
# Compile with:
#   zeus build examples/train/cluster_worker.zs --lib -o examples/train/libcluster_worker.so
#
# Only fixed-size weights and optimizer state live in `keep` memory across calls.
# Each `step_grads` / `eval_model` call builds a fresh autograd Tape in the call's
# arena, which is freed automatically when the call returns.
import "tensor.zs"

const IN_DIM = 2
const HIDDEN = 8
const OUT_DIM = 1
const PARAMS = IN_DIM * HIDDEN + HIDDEN + HIDDEN * OUT_DIM + OUT_DIM

keep w1_keep = rand_weights(IN_DIM, HIDDEN, 11)
keep b1_keep: Float32[] = Array.new(HIDDEN, 0)
keep w2_keep = rand_weights(HIDDEN, OUT_DIM, 29)
keep b2_keep: Float32[] = Array.new(OUT_DIM, 0)
keep opt_m: Float32[] = Array.new(PARAMS, 0)
keep opt_v: Float32[] = Array.new(PARAMS, 0)
keep opt_step: Int[] = [0]

def _build_tape(w1_d: Float32[], b1_d: Float32[], w2_d: Float32[], b2_d: Float32[]) -> Tape
  t = new_tape()
  t.param(IN_DIM, HIDDEN, w1_d.slice(0, w1_d.length))
  t.param(1, HIDDEN, b1_d.slice(0, b1_d.length))
  t.param(HIDDEN, OUT_DIM, w2_d.slice(0, w2_d.length))
  t.param(1, OUT_DIM, b2_d.slice(0, b2_d.length))
  t
end

def _forward(t: Tape, x: Float32[], count: Int) -> Int
  tx = t.value(count, IN_DIM, x)
  h = t.tanh_op(t.add_bias(t.matmul(tx, 0), 1))
  t.add_bias(t.matmul(h, 2), 3)
end

# Reset weights and AdamW state deterministically. Returns total parameter count.
export def init_model(seed: Int) -> Int
  w1_d = rand_weights(IN_DIM, HIDDEN, seed)
  w2_d = rand_weights(HIDDEN, OUT_DIM, seed + 17)
  for i in 0...w1_d.length
    w1_keep[i] = w1_d[i]
  end
  for i in 0...HIDDEN
    b1_keep[i] = 0
  end
  for i in 0...w2_d.length
    w2_keep[i] = w2_d[i]
  end
  b2_keep[0] = 0
  for i in 0...PARAMS
    opt_m[i] = 0
    opt_v[i] = 0
  end
  opt_step[0] = 0
  PARAMS
end

# Run forward + backward on this worker's shard and flatten gradients into `grads_out`.
# Returns the local shard MSE loss.
export def step_grads(x: Float32[], y: Float32[], batch_size: Int, grads_out: Float32[]) -> Float
  assert(grads_out.length == PARAMS)
  t = _build_tape(w1_keep, b1_keep, w2_keep, b2_keep)
  pred = _forward(t, x, batch_size)
  ty = t.value(batch_size, OUT_DIM, y)
  loss_node = t.mse_loss(pred, ty)
  loss = t.item(loss_node)
  t.backward(loss_node)

  at = 0
  for p in t.params
    g = t.nodes[p].grad
    for i in 0...g.length
      grads_out[at] = g[i]
      at += 1
    end
  end
  loss
end

# Apply one clipped AdamW step using synchronized gradients in `grads_in`.
export def apply_grads(grads_in: Float32[], lr: Float, max_norm: Float) -> Int
  assert(grads_in.length == PARAMS)
  # Global L2 norm clip
  sq = 0.0
  for i in 0...PARAMS
    d = grads_in[i].to_f
    sq += d * d
  end
  norm = sq.sqrt
  clip = if norm > max_norm and norm > 0.0
    (max_norm / norm).to_f32
  else
    1.0.to_f32
  end

  step = opt_step[0] + 1
  opt_step[0] = step
  let b1: Float32 = 0.9
  let b2: Float32 = 0.999
  let one_b1: Float32 = 0.1
  let one_b2: Float32 = 0.001
  lr_t = (lr / (1.0 - 0.9.pow(step))).to_f32
  v_scale = (1.0 / (1.0 - 0.999.pow(step))).to_f32
  let eps: Float32 = 0.00000001

  at = 0
  for i in 0...w1_keep.length
    d = grads_in[at] * clip
    mi = opt_m[at] * b1 + d * one_b1
    vi = opt_v[at] * b2 + d * d * one_b2
    opt_m[at] = mi
    opt_v[at] = vi
    w1_keep[i] -= lr_t * mi / ((vi * v_scale).sqrt + eps)
    at += 1
  end
  for i in 0...b1_keep.length
    d = grads_in[at] * clip
    mi = opt_m[at] * b1 + d * one_b1
    vi = opt_v[at] * b2 + d * d * one_b2
    opt_m[at] = mi
    opt_v[at] = vi
    b1_keep[i] -= lr_t * mi / ((vi * v_scale).sqrt + eps)
    at += 1
  end
  for i in 0...w2_keep.length
    d = grads_in[at] * clip
    mi = opt_m[at] * b1 + d * one_b1
    vi = opt_v[at] * b2 + d * d * one_b2
    opt_m[at] = mi
    opt_v[at] = vi
    w2_keep[i] -= lr_t * mi / ((vi * v_scale).sqrt + eps)
    at += 1
  end
  for i in 0...b2_keep.length
    d = grads_in[at] * clip
    mi = opt_m[at] * b1 + d * one_b1
    vi = opt_v[at] * b2 + d * d * one_b2
    opt_m[at] = mi
    opt_v[at] = vi
    b2_keep[i] -= lr_t * mi / ((vi * v_scale).sqrt + eps)
    at += 1
  end
  step
end

# Evaluate the current model on `x` (count x 2) and write predictions to `preds_out`.
export def eval_model(x: Float32[], y: Float32[], count: Int, preds_out: Float32[]) -> Float
  assert(preds_out.length == count)
  t = _build_tape(w1_keep, b1_keep, w2_keep, b2_keep)
  pred = _forward(t, x, count)
  ty = t.value(count, OUT_DIM, y)
  loss = t.item(t.mse_loss(pred, ty))
  for i in 0...count
    preds_out[i] = t.nodes[pred].data[i]
  end
  loss
end
