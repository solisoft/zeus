# Generic optimizers, learning-rate schedules, and gradient clipping for Tape.
#
# An optimizer is made from the arrays of weights, in the order in which each tape
# gets them with `param`.
import "tensor.zs"

# Stochastic gradient descent with momentum and optional weight decay.
struct SGD
  lr: Float
  momentum: Float
  weight_decay: Float
  velocity: Float32[][]

  def step(tape: Tape)
    for k in 0...tape.params.length
      node = tape.nodes[tape.params[k]]
      v = @velocity[k]
      w = node.data
      g = node.grad
      lr = @lr.to_f32
      mom = @momentum.to_f32
      wd = @weight_decay.to_f32
      parallel for i in 0...w.length
        grad = g[i] + wd * w[i]
        vi = v[i] * mom + grad
        v[i] = vi
        w[i] -= lr * vi
      end
    end
  end
end

def sgd_for(weights: Float32[][], lr: Float, momentum: Float, weight_decay: Float) -> SGD
  let vel: Float32[][] = []
  for w in weights
    vel.push(Array.new(w.length, 0))
  end
  SGD.new(lr: lr, momentum: momentum, weight_decay: weight_decay, velocity: vel)
end

# AdamW optimizer with decoupled weight decay and bias correction.
struct AdamW
  lr: Float
  beta1: Float
  beta2: Float
  eps: Float
  weight_decay: Float
  done: Int
  m: Float32[][]
  v: Float32[][]

  def step(tape: Tape)
    @done += 1
    b1 = @beta1.to_f32
    b2 = @beta2.to_f32
    one_b1 = (1.0 - @beta1).to_f32
    one_b2 = (1.0 - @beta2).to_f32
    lr_t = (@lr / (1.0 - @beta1.pow(@done))).to_f32
    v_scale = (1.0 / (1.0 - @beta2.pow(@done))).to_f32
    decay = (1.0 - @lr * @weight_decay).to_f32
    eps = @eps.to_f32
    for k in 0...tape.params.length
      node = tape.nodes[tape.params[k]]
      w = node.data
      g = node.grad
      mk = @m[k]
      vk = @v[k]
      parallel for i in 0...w.length
        d = g[i]
        mi = mk[i] * b1 + d * one_b1
        vi = vk[i] * b2 + d * d * one_b2
        mk[i] = mi
        vk[i] = vi
        w[i] = w[i] * decay - lr_t * mi / ((vi * v_scale).sqrt + eps)
      end
    end
  end

  # Save AdamW step counter, per-tensor lengths, and moments (`m`, `v`) atomically via `.part`.
  def save_state(path: String)
    part = "#{path}.part"
    let header: Int[] = [@done, @m.length]
    for mk in @m
      header.push(mk.length)
    end
    File.write(part, header.to_bytes)
    for mk in @m
      File.append(part, mk.to_bytes)
    end
    for vk in @v
      File.append(part, vk.to_bytes)
    end
    File.rename(part, path)
  end

  # Validate header, tensor sizes, and file length completely before restoring state.
  def load_state(path: String)
    bytes = File.read(path).bytes
    assert(bytes.length >= 16)
    head = Int.from_bytes(bytes.slice(0, 16))
    new_done = head[0]
    count = head[1]
    assert(new_done >= 0 and count == @m.length)
    meta_bytes = (2 + count) * 8
    assert(bytes.length >= meta_bytes)
    sizes = Int.from_bytes(bytes.slice(16, meta_bytes))
    expected_bytes = meta_bytes
    for k in 0...count
      assert(sizes[k] == @m[k].length)
      expected_bytes += sizes[k] * 8
    end
    assert(bytes.length == expected_bytes)
    # All checks passed: decode and commit state.
    at = meta_bytes
    for k in 0...count
      last = at + sizes[k] * 4
      loaded = Float32.from_bytes(bytes.slice(at, last))
      for i in 0...sizes[k]
        @m[k][i] = loaded[i]
      end
      at = last
    end
    for k in 0...count
      last = at + sizes[k] * 4
      loaded = Float32.from_bytes(bytes.slice(at, last))
      for i in 0...sizes[k]
        @v[k][i] = loaded[i]
      end
      at = last
    end
    @done = new_done
  end
end

def adamw_for(weights: Float32[][], lr: Float, weight_decay: Float) -> AdamW
  let m: Float32[][] = []
  let v: Float32[][] = []
  for w in weights
    m.push(Array.new(w.length, 0))
    v.push(Array.new(w.length, 0))
  end
  AdamW.new(lr: lr, beta1: 0.9, beta2: 0.999, eps: 0.00000001, weight_decay: weight_decay, done: 0, m: m, v: v)
end

# RMSprop optimizer.
struct RMSprop
  lr: Float
  alpha: Float
  eps: Float
  sq: Float32[][]

  def step(tape: Tape)
    lr = @lr.to_f32
    a = @alpha.to_f32
    one_a = (1.0 - @alpha).to_f32
    eps = @eps.to_f32
    for k in 0...tape.params.length
      node = tape.nodes[tape.params[k]]
      w = node.data
      g = node.grad
      sk = @sq[k]
      parallel for i in 0...w.length
        d = g[i]
        s = sk[i] * a + d * d * one_a
        sk[i] = s
        w[i] -= lr * d / (s.sqrt + eps)
      end
    end
  end
end

def rmsprop_for(weights: Float32[][], lr: Float) -> RMSprop
  let sq: Float32[][] = []
  for w in weights
    sq.push(Array.new(w.length, 0))
  end
  RMSprop.new(lr: lr, alpha: 0.99, eps: 0.00000001, sq: sq)
end

# Rescale all parameter gradients so their combined L2 norm does not exceed `max_norm`.
# Returns the original L2 norm before clipping.
def clip_grad_norm(tape: Tape, max_norm: Float) -> Float
  sq = 0.0
  for p in tape.params
    g = tape.nodes[p].grad
    for i in 0...g.length
      d = g[i].to_f
      sq += d * d
    end
  end
  norm = sq.sqrt
  if norm > max_norm and norm > 0.0
    scale = (max_norm / norm).to_f32
    for p in tape.params
      g = tape.nodes[p].grad
      parallel for i in 0...g.length
        g[i] *= scale
      end
    end
  end
  norm
end

# Linear warmup followed by cosine decay between `max_lr` and `min_lr`.
def cosine_lr(step: Int, total_steps: Int, max_lr: Float, min_lr: Float, warmup_steps: Int) -> Float
  if warmup_steps > 0 and step < warmup_steps
    return max_lr * (step + 1).to_f / warmup_steps.to_f
  end
  if step >= total_steps
    return min_lr
  end
  denom = (total_steps - warmup_steps).to_f
  progress = (step - warmup_steps).to_f / denom
  pi = 3.141592653589793
  min_lr + 0.5 * (max_lr - min_lr) * (1.0 + Math.cos(pi * progress))
end

# Accumulates parameter gradients across multiple micro-batches before stepping.
# Allows large effective batch sizes inside small arenas / tight RAM budgets.
struct GradAccum
  grads: Float32[][]
  count: Int

  def zero
    for gk in @grads
      for i in 0...gk.length
        gk[i] = 0
      end
    end
    @count = 0
  end

  def accumulate(tape: Tape)
    assert(tape.params.length == @grads.length)
    for k in 0...tape.params.length
      g = tape.nodes[tape.params[k]].grad
      gk = @grads[k]
      assert(g.length == gk.length)
      for i in 0...g.length
        gk[i] += g[i]
      end
    end
    @count += 1
  end

  def apply_to(tape: Tape)
    assert(@count > 0 and tape.params.length == @grads.length)
    inv = (1.0 / @count.to_f).to_f32
    for k in 0...tape.params.length
      g = tape.nodes[tape.params[k]].grad
      gk = @grads[k]
      assert(g.length == gk.length)
      for i in 0...g.length
        g[i] = gk[i] * inv
      end
    end
  end
end

def grad_accum_for(weights: Float32[][]) -> GradAccum
  let grads: Float32[][] = []
  for w in weights
    grads.push(Array.new(w.length, 0))
  end
  GradAccum.new(grads: grads, count: 0)
end
