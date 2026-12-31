# Collaborative training (Local SGD) in a single pure-Zeus program.
#
# Each contributor starts from the current global weights, performs local steps
# on its own shard, and sends a symmetric Int8 weight delta to the coordinator.
# ALL validation happens on the coordinator side (never trusting contributors):
#   1. Reject mismatched lengths, NaN, or infinite scale (`decode_delta_checked`)
#   2. Clip per-delta L2 norm after decoding (`max_delta_norm`)
#   3. Optional validation-loss gate (`accepts_delta`)
#   4. Coordinate-wise trimmed mean across accepted contributors
#
# Note: this is a single-process simulation of Local SGD (no network, no outer
# DiLoCo momentum). Run `zeus run examples/train/collab/demo.zs` for the demo.
import "../optim.zs"
import "../tensor.zs"

# A compressed weight update from one contributor (`Int8` values + `Float32` scale).
struct Q8Delta
  scale: Float32
  values: Int8[]
end

# Compute `local - base` and quantize to symmetric Int8. A weight that is NaN or
# infinite goes in the scale, so that the coordinator refuses the message.
def encode_delta(base: Float32[], local: Float32[]) -> Q8Delta
  assert(base.length == local.length)
  let delta: Float32[] = Array.new(base.length, 0)
  max_abs = 0.0
  for i in 0...base.length
    d = local[i] - base[i]
    delta[i] = d
    a = d.abs.to_f
    max_abs = a if a > max_abs or a != a
  end
  scale = (max_abs / 127.0).to_f32
  let q: Int8[] = Array.new(delta.length, 0)
  if scale > 0 and scale - scale == 0
    inv = 1.0 / scale.to_f
    for i in 0...delta.length
      v = (delta[i].to_f * inv).round
      v = 127 if v > 127
      v = -127 if v < -127
      q[i] = v.to_i8
    end
  end
  Q8Delta.new(scale: scale, values: q)
end

# Coordinator-side decode + validation + L2 norm clipping.
# Returns `nil` for wrong length, negative/NaN/infinite scale, or non-finite values.
pure def decode_delta_checked(d: Q8Delta, expected_len: Int, max_norm: Float) -> Float32[]?
  return nil if d.values.length != expected_len
  s = d.scale.to_f
  # Reject NaN, negative, or infinite scale.
  return nil if s != s or s < 0.0 or (s - s) != 0.0
  let out: Float32[] = Array.new(expected_len, 0)
  return out if s == 0.0
  sq = 0.0
  for i in 0...expected_len
    v = (d.values[i].to_i.to_f * s).to_f32
    f = v.to_f
    return nil if f != f or (f - f) != 0.0
    out[i] = v
    sq += f * f
  end
  norm = sq.sqrt
  if norm > max_norm and norm > 0.0
    factor = (max_norm / norm).to_f32
    for i in 0...expected_len
      out[i] *= factor
    end
  end
  out
end

# Naive coordinate-wise mean (vulnerable to even a single poisoned contributor).
def mean_deltas(deltas: Float32[][]) -> Float32[]
  assert(deltas.length > 0)
  n = deltas[0].length
  for d in deltas
    assert(d.length == n)
  end
  let out: Float32[] = Array.new(n, 0)
  inv = (1.0 / deltas.length.to_f).to_f32
  for d in deltas
    for i in 0...n
      out[i] += d[i] * inv
    end
  end
  out
end

# Coordinate-wise trimmed mean: drops the `trim` smallest and `trim` largest
# values per parameter before averaging.
def trimmed_mean_deltas(deltas: Float32[][], trim: Int) -> Float32[]
  k = deltas.length
  assert(k > 0 and trim >= 0 and trim * 2 < k)
  n = deltas[0].length
  for d in deltas
    assert(d.length == n)
  end
  let out: Float32[] = Array.new(n, 0)
  kept = k - trim * 2
  let col: Float32[] = Array.new(k, 0)
  for i in 0...n
    for c in 0...k
      col[c] = deltas[c][i]
    end
    sorted = col.sort
    total = 0.0
    for j in trim...k - trim
      total += sorted[j].to_f
    end
    out[i] = (total / kept.to_f).to_f32
  end
  out
end

# Reject any delta whose application makes validation loss worse than
# `base_loss + max_increase`, or produces NaN.
pure def accepts_delta(base_loss: Float, after_loss: Float, max_increase: Float) -> Bool
  after_loss == after_loss and after_loss <= base_loss + max_increase
end

# Run `local_steps` of SGD on a 2-layer XOR shard and return the updated flat weights.
def local_train(base: Float32[], x: Float32[], y: Float32[], count: Int, local_steps: Int, lr: Float) -> Float32[]
  w1 = base.slice(0, 16)
  b1 = base.slice(16, 24)
  w2 = base.slice(24, 32)
  b2 = base.slice(32, 33)
  opt = sgd_for([w1, b1, w2, b2], lr, 0.0, 0.0)
  for _ in 0...local_steps
    arena
      t = new_tape()
      pw1 = t.param(2, 8, w1)
      pb1 = t.param(1, 8, b1)
      pw2 = t.param(8, 1, w2)
      pb2 = t.param(1, 1, b2)
      tx = t.value(count, 2, x)
      ty = t.value(count, 1, y)
      h = t.tanh_op(t.add_bias(t.matmul(tx, pw1), pb1))
      pred = t.add_bias(t.matmul(h, pw2), pb2)
      loss = t.mse_loss(pred, ty)
      t.backward(loss)
      clip_grad_norm(t, 5.0)
      opt.step(t)
    end
  end
  let out: Float32[] = Array.new(33, 0)
  for i in 0...16
    out[i] = w1[i]
  end
  for i in 0...8
    out[16 + i] = b1[i]
  end
  for i in 0...8
    out[24 + i] = w2[i]
  end
  out[32] = b2[0]
  out
end

def eval_xor(weights: Float32[]) -> Float
  let xs: Float32[] = [0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0]
  let ys: Float32[] = [0.0, 1.0, 1.0, 0.0]
  arena
    t = new_tape()
    pw1 = t.value(2, 8, weights.slice(0, 16))
    pb1 = t.value(1, 8, weights.slice(16, 24))
    pw2 = t.value(8, 1, weights.slice(24, 32))
    pb2 = t.value(1, 1, weights.slice(32, 33))
    h = t.tanh_op(t.add_bias(t.matmul(t.value(4, 2, xs), pw1), pb1))
    pred = t.add_bias(t.matmul(h, pw2), pb2)
    t.item(t.mse_loss(pred, t.value(4, 1, ys)))
  end
end

def initial_weights -> Float32[]
  w1 = rand_weights(2, 8, 11)
  w2 = rand_weights(8, 1, 29)
  let out: Float32[] = Array.new(33, 0)
  for i in 0...16
    out[i] = w1[i]
  end
  for i in 0...8
    out[24 + i] = w2[i]
  end
  out
end

# Simulate 4 honest contributors + 1 malicious attacker crafting its own Q8Delta
# directly (bypassing `encode_delta`). The coordinator clips norm AFTER decoding.
def run_simulation(robust: Bool) -> Float
  let xs: Float32[] = [0.0, 0.0, 0.0, 1.0, 1.0, 0.0, 1.0, 1.0]
  let ys: Float32[] = [0.0, 1.0, 1.0, 0.0]
  weights = initial_weights()
  rounds = 80
  local_steps = 8
  for _ in 0...rounds
    let deltas: Float32[][] = []
    for worker in 0...4
      b = (worker + 1) % 4
      sx = [xs[worker * 2], xs[worker * 2 + 1], xs[b * 2], xs[b * 2 + 1]]
      sy = [ys[worker], ys[b]]
      updated = local_train(weights, sx, sy, 2, local_steps, 0.1)
      if robust
        raw_msg = encode_delta(weights, updated)
        checked = decode_delta_checked(raw_msg, 33, 1.0)
        deltas.push(checked) if checked != nil
      else
        let raw: Float32[] = Array.new(33, 0)
        for i in 0...33
          raw[i] = updated[i] - weights[i]
        end
        deltas.push(raw)
      end
    end
    # Malicious attacker crafts its own unclipped Q8Delta (+25 on every weight).
    let evil_q: Int8[] = Array.new(33, 127)
    evil_msg = Q8Delta.new(scale: (25.0 / 127.0).to_f32, values: evil_q)
    if robust
      checked = decode_delta_checked(evil_msg, 33, 1.0)
      deltas.push(checked) if checked != nil
    else
      let poison: Float32[] = Array.new(33, 25.0)
      deltas.push(poison)
    end
    agg = if robust
      trimmed_mean_deltas(deltas, 1)
    else
      mean_deltas(deltas)
    end
    for i in 0...33
      weights[i] += agg[i]
    end
  end
  eval_xor(weights)
end
