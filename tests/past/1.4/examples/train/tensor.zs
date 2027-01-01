# A reverse-mode autograd engine on Float32 tensors, in pure Zeus.
#
# The weights are arrays that stay. The tape of a step is made in an `arena`, and
# goes away with it:
#
#   weights = rand_weights(2, 4, 1)
#   for step in 0...steps
#     arena
#       tape = new_tape()
#       w = tape.param(2, 4, weights)
#       y = tape.matmul(tape.value(8, 2, batch_x), w)
#       loss = tape.mse_loss(y, tape.value(8, 4, batch_y))
#       tape.backward(loss)
#       opt.step(tape)
#     end
#   end
#
# A tape that lives longer keeps all the tensors of all its steps.

const OP_LEAF = 0
const OP_ADD = 1
const OP_ADD_BIAS = 2
const OP_SUB = 3
const OP_MUL = 4
const OP_SCALE = 5
const OP_MATMUL = 6
const OP_RELU = 7
const OP_SILU = 8
const OP_TANH = 9
const OP_RMSNORM = 10
const OP_SUM = 11
const OP_MEAN = 12
const OP_MSE = 13
const OP_CROSS_ENTROPY = 14
const OP_EMBEDDING = 15
const OP_TRANSPOSE = 16
const OP_SOFTMAX_ROWS = 17
const OP_CAUSAL_MASK = 18
const OP_SLICE_COLS = 19
const OP_CONCAT_COLS = 20
const OP_MUL_ROW = 21
const OP_GELU = 22
const OP_ROPE = 23
const OP_DROPOUT = 24
const OP_LAYERNORM = 25
const OP_CROSS_ENTROPY_MASKED = 26

# A single tensor node stored in a Tape.
struct Node
  op: Int
  rows: Int
  cols: Int
  a: Int
  b: Int
  scalar: Float32
  ids: Int[]
  data: Float32[]
  grad: Float32[]
  requires_grad: Bool
end

# Dynamic computation graph (tape) holding parameters and intermediates.
struct Tape
  nodes: Node[]
  params: Int[]

  # Register a trainable parameter tensor (rows x cols). An optimizer changes `data`.
  def param(rows: Int, cols: Int, data: Float32[]) -> Int
    assert(data.length == rows * cols)
    id = @nodes.length
    @nodes.push(Node.new(
      op: OP_LEAF,
      rows: rows,
      cols: cols,
      a: -1,
      b: -1,
      scalar: 0,
      ids: [],
      data: data,
      grad: Array.new(rows * cols, 0),
      requires_grad: true
    ))
    @params.push(id)
    id
  end

  # Register a non-trainable input/target tensor (rows x cols).
  def value(rows: Int, cols: Int, data: Float32[]) -> Int
    assert(data.length == rows * cols)
    id = @nodes.length
    @nodes.push(Node.new(
      op: OP_LEAF,
      rows: rows,
      cols: cols,
      a: -1,
      b: -1,
      scalar: 0,
      ids: [],
      data: data,
      grad: Array.new(rows * cols, 0),
      requires_grad: false
    ))
    id
  end

  # Return the scalar float value of a 1x1 node.
  def item(id: Int) -> Float
    assert(@nodes[id].data.length == 1)
    @nodes[id].data[0].to_f
  end

  def _push(op: Int, rows: Int, cols: Int, a: Int, b: Int, scalar: Float32, ids: Int[], data: Float32[]) -> Int
    req = @nodes[a].requires_grad
    req = true if b >= 0 and @nodes[b].requires_grad
    id = @nodes.length
    @nodes.push(Node.new(
      op: op,
      rows: rows,
      cols: cols,
      a: a,
      b: b,
      scalar: scalar,
      ids: ids,
      data: data,
      grad: Array.new(rows * cols, 0),
      requires_grad: req
    ))
    id
  end

  # Elementwise addition: a + b (same shape).
  def add(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(na.rows == nb.rows and na.cols == nb.cols)
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      out[i] = na.data[i] + nb.data[i]
    end
    @_push(OP_ADD, na.rows, na.cols, a, b, 0, [], out)
  end

  # Add a row bias b (1 x cols) to every row of a (rows x cols).
  def add_bias(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(nb.rows == 1 and nb.cols == na.cols)
    rows = na.rows
    cols = na.cols
    let out: Float32[] = Array.new(na.data.length, 0)
    for r in 0...rows
      at = r * cols
      for c in 0...cols
        out[at + c] = na.data[at + c] + nb.data[c]
      end
    end
    @_push(OP_ADD_BIAS, rows, cols, a, b, 0, [], out)
  end

  # Elementwise subtraction: a - b (same shape).
  def sub(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(na.rows == nb.rows and na.cols == nb.cols)
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      out[i] = na.data[i] - nb.data[i]
    end
    @_push(OP_SUB, na.rows, na.cols, a, b, 0, [], out)
  end

  # Elementwise product: a * b (same shape).
  def mul(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(na.rows == nb.rows and na.cols == nb.cols)
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      out[i] = na.data[i] * nb.data[i]
    end
    @_push(OP_MUL, na.rows, na.cols, a, b, 0, [], out)
  end

  # Multiply a tensor by a scalar constant.
  def scale(a: Int, s: Float) -> Int
    na = @nodes[a]
    sf = s.to_f32
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      out[i] = na.data[i] * sf
    end
    @_push(OP_SCALE, na.rows, na.cols, a, -1, sf, [], out)
  end

  # Matrix multiplication: [m, k] @ [k, n] -> [m, n].
  def matmul(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(na.cols == nb.rows)
    m = na.rows
    k = na.cols
    n = nb.cols
    let out: Float32[] = Array.new(m * n, 0)
    if m * k * n >= GPU_MATMUL_MIN and GPU.ready?
      _set_product_gpu(na.data, nb.data, out, m, k, n)
    else
      _add_product(na.data, nb.data, out, m, k, n)
    end
    @_push(OP_MATMUL, m, n, a, b, 0, [], out)
  end

  # Rectified linear unit: max(0, x).
  def relu(a: Int) -> Int
    na = @nodes[a]
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      x = na.data[i]
      out[i] = if x > 0
        x
      else
        0
      end
    end
    @_push(OP_RELU, na.rows, na.cols, a, -1, 0, [], out)
  end

  # SiLU / Swish: x * sigmoid(x).
  def silu(a: Int) -> Int
    na = @nodes[a]
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      x = na.data[i]
      sig = (1.0 / (1.0 + Math.exp(-x))).to_f32
      out[i] = x * sig
    end
    @_push(OP_SILU, na.rows, na.cols, a, -1, 0, [], out)
  end

  # Hyperbolic tangent: tanh(x).
  def tanh_op(a: Int) -> Int
    na = @nodes[a]
    let out: Float32[] = Array.new(na.data.length, 0)
    for i in 0...out.length
      x = na.data[i]
      out[i] = Math.tanh(x)
    end
    @_push(OP_TANH, na.rows, na.cols, a, -1, 0, [], out)
  end

  # Row-wise RMSNorm: x / sqrt(mean(x^2) + eps).
  def rmsnorm(a: Int, eps: Float) -> Int
    na = @nodes[a]
    rows = na.rows
    cols = na.cols
    let out: Float32[] = Array.new(na.data.length, 0)
    for r in 0...rows
      at = r * cols
      sq = 0.0
      for c in 0...cols
        v = na.data[at + c].to_f
        sq += v * v
      end
      inv = (1.0 / (sq / cols.to_f + eps).sqrt).to_f32
      for c in 0...cols
        out[at + c] = na.data[at + c] * inv
      end
    end
    @_push(OP_RMSNORM, rows, cols, a, -1, eps.to_f32, [], out)
  end

  # Embedding lookup: table [vocab, dim], ids [len] -> [len, dim].
  def embedding(table: Int, ids: Int[]) -> Int
    nt = @nodes[table]
    dim = nt.cols
    let out: Float32[] = Array.new(ids.length * dim, 0)
    for r in 0...ids.length
      row = ids[r]
      assert(row >= 0 and row < nt.rows)
      src = row * dim
      dst = r * dim
      for c in 0...dim
        out[dst + c] = nt.data[src + c]
      end
    end
    @_push(OP_EMBEDDING, ids.length, dim, table, -1, 0, ids, out)
  end

  # [rows, cols] -> [cols, rows].
  def transpose(a: Int) -> Int
    na = @nodes[a]
    @_push(OP_TRANSPOSE, na.cols, na.rows, a, -1, 0, [], _turned(na.data, na.rows, na.cols))
  end

  # Makes each row positive, with a sum of 1: exp(x) over the sum of the exp.
  def softmax_rows(a: Int) -> Int
    na = @nodes[a]
    rows = na.rows
    cols = na.cols
    let out: Float32[] = Array.new(rows * cols, 0)
    for r in 0...rows
      at = r * cols
      best = na.data[at]
      for c in 1...cols
        best = na.data[at + c] if na.data[at + c] > best
      end
      total = 0.0
      for c in 0...cols
        out[at + c] = Math.exp(na.data[at + c] - best)
        total += out[at + c].to_f
      end
      for c in 0...cols
        out[at + c] = (out[at + c].to_f / total).to_f32
      end
    end
    @_push(OP_SOFTMAX_ROWS, rows, cols, a, -1, 0, [], out)
  end

  # Hides what comes later: in a [T, T] table of scores, those over the diagonal
  # get so small that `softmax_rows` makes them 0.
  def causal_mask(a: Int) -> Int
    na = @nodes[a]
    size = na.rows
    assert(na.cols == size)
    let out: Float32[] = Array.new(size * size, -1000000000.0)
    for r in 0...size
      for c in 0..r
        out[r * size + c] = na.data[r * size + c]
      end
    end
    @_push(OP_CAUSAL_MASK, size, size, a, -1, 0, [], out)
  end

  # `width` columns from `from` on: [rows, cols] -> [rows, width].
  def slice_cols(a: Int, from: Int, width: Int) -> Int
    na = @nodes[a]
    assert(from >= 0 and width > 0 and from + width <= na.cols)
    let out: Float32[] = Array.new(na.rows * width, 0)
    for r in 0...na.rows
      for c in 0...width
        out[r * width + c] = na.data[r * na.cols + from + c]
      end
    end
    @_push(OP_SLICE_COLS, na.rows, width, a, -1, 0, [from], out)
  end

  # Side by side: [rows, c1] and [rows, c2] -> [rows, c1 + c2].
  def concat_cols(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(na.rows == nb.rows)
    cols = na.cols + nb.cols
    let out: Float32[] = Array.new(na.rows * cols, 0)
    for r in 0...na.rows
      for c in 0...na.cols
        out[r * cols + c] = na.data[r * na.cols + c]
      end
      for c in 0...nb.cols
        out[r * cols + na.cols + c] = nb.data[r * nb.cols + c]
      end
    end
    @_push(OP_CONCAT_COLS, na.rows, cols, a, b, 0, [], out)
  end

  # Each of the T rows of q looks at the rows of k up to its own, and takes a mean
  # of those of v: [T, dim] three times -> [T, dim].
  def causal_attention(q: Int, k: Int, v: Int) -> Int
    scores = @scale(@matmul(q, @transpose(k)), 1.0 / @nodes[q].cols.to_f.sqrt)
    @matmul(@softmax_rows(@causal_mask(scores)), v)
  end

  # The same with the columns in `heads` parts, where each looks at its own rows.
  def multihead_causal_attention(q: Int, k: Int, v: Int, heads: Int) -> Int
    dim = @nodes[q].cols
    assert(heads > 0 and dim % heads == 0)
    width = dim / heads
    out = -1
    for h in 0...heads
      from = h * width
      part = @causal_attention(@slice_cols(q, from, width), @slice_cols(k, from, width), @slice_cols(v, from, width))
      out = if h == 0
        part
      else
        @concat_cols(out, part)
      end
    end
    out
  end

  # Multiply every row of `a` [rows, cols] elementwise by `b` [1, cols].
  def mul_row(a: Int, b: Int) -> Int
    na = @nodes[a]
    nb = @nodes[b]
    assert(nb.rows == 1 and nb.cols == na.cols)
    rows = na.rows
    cols = na.cols
    let out: Float32[] = Array.new(na.data.length, 0)
    for r in 0...rows
      at = r * cols
      for c in 0...cols
        out[at + c] = na.data[at + c] * nb.data[c]
      end
    end
    @_push(OP_MUL_ROW, rows, cols, a, b, 0, [], out)
  end

  # RMSNorm with learnable scale vector `gamma` [1, cols].
  def rmsnorm_weighted(a: Int, gamma: Int, eps: Float) -> Int
    @mul_row(@rmsnorm(a, eps), gamma)
  end

  # Row-wise LayerNorm: (x - mean) / sqrt(var + eps).
  def layernorm(a: Int, eps: Float) -> Int
    na = @nodes[a]
    rows = na.rows
    cols = na.cols
    let out: Float32[] = Array.new(na.data.length, 0)
    for r in 0...rows
      at = r * cols
      total = 0.0
      for c in 0...cols
        total += na.data[at + c].to_f
      end
      mean = total / cols.to_f
      var_sum = 0.0
      for c in 0...cols
        d = na.data[at + c].to_f - mean
        var_sum += d * d
      end
      inv = 1.0 / (var_sum / cols.to_f + eps).sqrt
      for c in 0...cols
        out[at + c] = ((na.data[at + c].to_f - mean) * inv).to_f32
      end
    end
    @_push(OP_LAYERNORM, rows, cols, a, -1, eps.to_f32, [], out)
  end

  # LayerNorm with learnable scale `gamma` [1, cols] and shift `beta` [1, cols].
  def layernorm_weighted(a: Int, gamma: Int, beta: Int, eps: Float) -> Int
    @add_bias(@mul_row(@layernorm(a, eps), gamma), beta)
  end

  # GELU activation (tanh approximation).
  def gelu(a: Int) -> Int
    na = @nodes[a]
    let out: Float32[] = Array.new(na.data.length, 0)
    c = 0.7978845608028654
    for i in 0...out.length
      x = na.data[i].to_f
      u = c * (x + 0.044715 * x * x * x)
      t = _safe_tanh(u)
      out[i] = (0.5 * x * (1.0 + t)).to_f32
    end
    @_push(OP_GELU, na.rows, na.cols, a, -1, 0, [], out)
  end

  # Rotary Position Embeddings (RoPE) on [seq_len, dim] (`dim` must be even).
  def rope(a: Int) -> Int
    na = @nodes[a]
    rows = na.rows
    cols = na.cols
    assert(cols % 2 == 0)
    half = cols / 2
    let out: Float32[] = Array.new(na.data.length, 0)
    for r in 0...rows
      at = r * cols
      for p in 0...half
        freq = 1.0 / 10000.0.pow((2 * p).to_f / cols.to_f)
        angle = r.to_f * freq
        cs = Math.cos(angle)
        sn = Math.sin(angle)
        x0 = na.data[at + p * 2].to_f
        x1 = na.data[at + p * 2 + 1].to_f
        out[at + p * 2] = (x0 * cs - x1 * sn).to_f32
        out[at + p * 2 + 1] = (x0 * sn + x1 * cs).to_f32
      end
    end
    @_push(OP_ROPE, rows, cols, a, -1, 0, [], out)
  end

  # Multi-head causal self-attention with per-head RoPE so every head gets all frequencies.
  def multihead_causal_attention_rope(q: Int, k: Int, v: Int, heads: Int) -> Int
    dim = @nodes[q].cols
    assert(heads > 0 and dim % heads == 0)
    width = dim / heads
    assert(width % 2 == 0)
    out = -1
    for h in 0...heads
      from = h * width
      qh = @rope(@slice_cols(q, from, width))
      kh = @rope(@slice_cols(k, from, width))
      vh = @slice_cols(v, from, width)
      part = @causal_attention(qh, kh, vh)
      out = if h == 0
        part
      else
        @concat_cols(out, part)
      end
    end
    out
  end

  # Inverted dropout: returns `a` unchanged when `training` is false or `rate <= 0`.
  def dropout(a: Int, rate: Float, seed: Int, training: Bool) -> Int
    return a if not training or rate <= 0.0
    assert(rate < 1.0)
    na = @nodes[a]
    scale = (1.0 / (1.0 - rate)).to_f32
    let mask: Int[] = Array.new(na.data.length, 0)
    let out: Float32[] = Array.new(na.data.length, 0)
    s = _mix_seed(seed)
    for i in 0...out.length
      s = _lcg_next(s)
      keep = s.to_f / 2_147_483_647.0 >= rate
      if keep
        mask[i] = 1
        out[i] = na.data[i] * scale
      end
    end
    @_push(OP_DROPOUT, na.rows, na.cols, a, -1, scale, mask, out)
  end

  # SwiGLU gated feed-forward block: silu(x @ w_gate) * (x @ w_up).
  def swiglu(x: Int, w_gate: Int, w_up: Int) -> Int
    @mul(@silu(@matmul(x, w_gate)), @matmul(x, w_up))
  end

  # LoRA linear layer: x @ w_frozen + scale * ((x @ a) @ b).
  # Pass `w_frozen` via `tape.value(...)` so only low-rank `a` and `b` train.
  def lora_linear(x: Int, w_frozen: Int, a: Int, b: Int, scale: Float) -> Int
    base = @matmul(x, w_frozen)
    delta = @scale(@matmul(@matmul(x, a), b), scale)
    @add(base, delta)
  end

  # Sum of all elements -> 1x1 tensor.
  def sum_all(a: Int) -> Int
    na = @nodes[a]
    total = 0.0
    for i in 0...na.data.length
      total += na.data[i].to_f
    end
    @_push(OP_SUM, 1, 1, a, -1, 0, [], [total.to_f32])
  end

  # Mean of all elements -> 1x1 tensor.
  def mean_all(a: Int) -> Int
    na = @nodes[a]
    total = 0.0
    for i in 0...na.data.length
      total += na.data[i].to_f
    end
    mean = total / na.data.length.to_f
    @_push(OP_MEAN, 1, 1, a, -1, 0, [], [mean.to_f32])
  end

  # Mean squared error loss: mean((pred - target)^2) -> 1x1 tensor.
  def mse_loss(pred: Int, target: Int) -> Int
    np = @nodes[pred]
    nt = @nodes[target]
    assert(np.rows == nt.rows and np.cols == nt.cols)
    total = 0.0
    for i in 0...np.data.length
      d = (np.data[i] - nt.data[i]).to_f
      total += d * d
    end
    mean = total / np.data.length.to_f
    @_push(OP_MSE, 1, 1, pred, target, 0, [], [mean.to_f32])
  end

  # Row-wise softmax cross-entropy loss: logits [rows, classes], targets [rows] -> 1x1 tensor.
  def cross_entropy_rows(logits: Int, targets: Int[]) -> Int
    nl = @nodes[logits]
    rows = nl.rows
    cols = nl.cols
    assert(targets.length == rows)
    total = 0.0
    for r in 0...rows
      at = r * cols
      best = nl.data[at]
      for c in 1...cols
        best = nl.data[at + c] if nl.data[at + c] > best
      end
      denom = 0.0
      for c in 0...cols
        denom += Math.exp(nl.data[at + c] - best).to_f
      end
      t = targets[r]
      assert(t >= 0 and t < cols)
      logp = (nl.data[at + t] - best).to_f - Math.log(denom)
      total -= logp
    end
    mean = total / rows.to_f
    @_push(OP_CROSS_ENTROPY, 1, 1, logits, -1, 0, targets, [mean.to_f32])
  end

  # Row-wise softmax cross-entropy skipping rows whose target equals `ignore_index`.
  # Ignored rows contribute zero loss and zero gradient (useful for padded batches / SFT).
  def cross_entropy_masked(logits: Int, targets: Int[], ignore_index: Int) -> Int
    nl = @nodes[logits]
    rows = nl.rows
    cols = nl.cols
    assert(targets.length == rows)
    let kept: Int[] = Array.new(rows, -1)
    total = 0.0
    active = 0
    for r in 0...rows
      t = targets[r]
      next if t == ignore_index
      assert(t >= 0 and t < cols)
      kept[r] = t
      at = r * cols
      best = nl.data[at]
      for c in 1...cols
        best = nl.data[at + c] if nl.data[at + c] > best
      end
      denom = 0.0
      for c in 0...cols
        denom += Math.exp(nl.data[at + c] - best).to_f
      end
      logp = (nl.data[at + t] - best).to_f - Math.log(denom)
      total -= logp
      active += 1
    end
    assert(active > 0)
    mean = total / active.to_f
    @_push(OP_CROSS_ENTROPY_MASKED, 1, 1, logits, -1, 0, kept, [mean.to_f32])
  end

  # Backpropagate from a scalar loss node to all ancestor tensors requiring gradients.
  def backward(loss: Int)
    assert(@nodes[loss].data.length == 1)
    @nodes[loss].grad[0] = 1
    idx = loss
    while idx >= 0
      node = @nodes[idx]
      if node.requires_grad and node.op != OP_LEAF
        @_backward_node(idx)
      end
      idx -= 1
    end
  end

  def _backward_node(idx: Int)
    n = @nodes[idx]
    op = n.op
    if op == OP_ADD
      na = @nodes[n.a]
      nb = @nodes[n.b]
      for i in 0...n.grad.length
        g = n.grad[i]
        na.grad[i] += g if na.requires_grad
        nb.grad[i] += g if nb.requires_grad
      end
    elsif op == OP_ADD_BIAS
      na = @nodes[n.a]
      nb = @nodes[n.b]
      rows = n.rows
      cols = n.cols
      for r in 0...rows
        at = r * cols
        for c in 0...cols
          g = n.grad[at + c]
          na.grad[at + c] += g if na.requires_grad
          nb.grad[c] += g if nb.requires_grad
        end
      end
    elsif op == OP_SUB
      na = @nodes[n.a]
      nb = @nodes[n.b]
      for i in 0...n.grad.length
        g = n.grad[i]
        na.grad[i] += g if na.requires_grad
        nb.grad[i] -= g if nb.requires_grad
      end
    elsif op == OP_MUL
      na = @nodes[n.a]
      nb = @nodes[n.b]
      for i in 0...n.grad.length
        g = n.grad[i]
        na.grad[i] += g * nb.data[i] if na.requires_grad
        nb.grad[i] += g * na.data[i] if nb.requires_grad
      end
    elsif op == OP_SCALE
      na = @nodes[n.a]
      if na.requires_grad
        s = n.scalar
        for i in 0...n.grad.length
          na.grad[i] += n.grad[i] * s
        end
      end
    elsif op == OP_MATMUL
      na = @nodes[n.a]
      nb = @nodes[n.b]
      m = na.rows
      k = na.cols
      cols = nb.cols
      if m * k * cols >= GPU_MATMUL_MIN and GPU.ready?
        _add_product_gpu_bt(n.grad, nb.data, na.grad, m, cols, k) if na.requires_grad
        _add_product_gpu_at(na.data, n.grad, nb.grad, k, m, cols) if nb.requires_grad
      else
        _add_product(n.grad, _turned(nb.data, k, cols), na.grad, m, cols, k) if na.requires_grad
        _add_product(_turned(na.data, m, k), n.grad, nb.grad, k, m, cols) if nb.requires_grad
      end
    elsif op == OP_RELU
      na = @nodes[n.a]
      if na.requires_grad
        for i in 0...n.grad.length
          na.grad[i] += n.grad[i] if na.data[i] > 0
        end
      end
    elsif op == OP_SILU
      na = @nodes[n.a]
      if na.requires_grad
        for i in 0...n.grad.length
          x = na.data[i]
          sig = (1.0 / (1.0 + Math.exp(-x))).to_f32
          dsig = sig + x * sig * (1 - sig)
          na.grad[i] += n.grad[i] * dsig
        end
      end
    elsif op == OP_TANH
      na = @nodes[n.a]
      if na.requires_grad
        for i in 0...n.grad.length
          y = n.data[i]
          na.grad[i] += n.grad[i] * (1 - y * y)
        end
      end
    elsif op == OP_RMSNORM
      na = @nodes[n.a]
      if na.requires_grad
        rows = n.rows
        cols = n.cols
        eps = n.scalar.to_f
        for r in 0...rows
          at = r * cols
          sq = 0.0
          same = 0.0
          for c in 0...cols
            x = na.data[at + c].to_f
            sq += x * x
            same += (n.data[at + c] * n.grad[at + c]).to_f
          end
          inv = (1.0 / (sq / cols.to_f + eps).sqrt).to_f32
          along = (same / cols.to_f).to_f32
          for c in 0...cols
            na.grad[at + c] += inv * (n.grad[at + c] - n.data[at + c] * along)
          end
        end
      end
    elsif op == OP_EMBEDDING
      nt = @nodes[n.a]
      if nt.requires_grad
        dim = nt.cols
        for r in 0...n.ids.length
          row = n.ids[r]
          src = r * dim
          dst = row * dim
          for c in 0...dim
            nt.grad[dst + c] += n.grad[src + c]
          end
        end
      end
    elsif op == OP_SUM
      na = @nodes[n.a]
      if na.requires_grad
        g = n.grad[0]
        for i in 0...na.grad.length
          na.grad[i] += g
        end
      end
    elsif op == OP_MEAN
      na = @nodes[n.a]
      if na.requires_grad
        g = (n.grad[0].to_f / na.data.length.to_f).to_f32
        for i in 0...na.grad.length
          na.grad[i] += g
        end
      end
    elsif op == OP_MSE
      np = @nodes[n.a]
      nt = @nodes[n.b]
      scale = (2.0 * n.grad[0].to_f / np.data.length.to_f).to_f32
      for i in 0...np.data.length
        d = (np.data[i] - nt.data[i]) * scale
        np.grad[i] += d if np.requires_grad
        nt.grad[i] -= d if nt.requires_grad
      end
    elsif op == OP_CROSS_ENTROPY
      nl = @nodes[n.a]
      if nl.requires_grad
        rows = nl.rows
        cols = nl.cols
        scale = (n.grad[0].to_f / rows.to_f).to_f32
        for r in 0...rows
          at = r * cols
          best = nl.data[at]
          for c in 1...cols
            best = nl.data[at + c] if nl.data[at + c] > best
          end
          denom = 0.0
          for c in 0...cols
            denom += Math.exp(nl.data[at + c] - best).to_f
          end
          t = n.ids[r]
          for c in 0...cols
            p = (Math.exp(nl.data[at + c] - best).to_f / denom).to_f32
            target = if c == t
              1.0.to_f32
            else
              0.0.to_f32
            end
            nl.grad[at + c] += (p - target) * scale
          end
        end
      end
    elsif op == OP_TRANSPOSE
      na = @nodes[n.a]
      if na.requires_grad
        for r in 0...n.rows
          for c in 0...n.cols
            na.grad[c * n.rows + r] += n.grad[r * n.cols + c]
          end
        end
      end
    elsif op == OP_SOFTMAX_ROWS
      na = @nodes[n.a]
      if na.requires_grad
        for r in 0...n.rows
          at = r * n.cols
          mean = 0.0
          for c in 0...n.cols
            mean += (n.data[at + c] * n.grad[at + c]).to_f
          end
          for c in 0...n.cols
            na.grad[at + c] += n.data[at + c] * (n.grad[at + c] - mean.to_f32)
          end
        end
      end
    elsif op == OP_CAUSAL_MASK
      na = @nodes[n.a]
      if na.requires_grad
        for r in 0...n.rows
          for c in 0..r
            na.grad[r * n.cols + c] += n.grad[r * n.cols + c]
          end
        end
      end
    elsif op == OP_SLICE_COLS
      na = @nodes[n.a]
      if na.requires_grad
        for r in 0...n.rows
          for c in 0...n.cols
            na.grad[r * na.cols + n.ids[0] + c] += n.grad[r * n.cols + c]
          end
        end
      end
    elsif op == OP_CONCAT_COLS
      na = @nodes[n.a]
      nb = @nodes[n.b]
      for r in 0...n.rows
        for c in 0...na.cols
          na.grad[r * na.cols + c] += n.grad[r * n.cols + c] if na.requires_grad
        end
        for c in 0...nb.cols
          nb.grad[r * nb.cols + c] += n.grad[r * n.cols + na.cols + c] if nb.requires_grad
        end
      end
    elsif op == OP_MUL_ROW
      na = @nodes[n.a]
      nb = @nodes[n.b]
      for r in 0...n.rows
        at = r * n.cols
        for c in 0...n.cols
          g = n.grad[at + c]
          na.grad[at + c] += g * nb.data[c] if na.requires_grad
          nb.grad[c] += g * na.data[at + c] if nb.requires_grad
        end
      end
    elsif op == OP_GELU
      na = @nodes[n.a]
      if na.requires_grad
        c = 0.7978845608028654
        for i in 0...n.grad.length
          x = na.data[i].to_f
          u = c * (x + 0.044715 * x * x * x)
          t = _safe_tanh(u)
          sech2 = 1.0 - t * t
          du = c * (1.0 + 3.0 * 0.044715 * x * x)
          dy = 0.5 * (1.0 + t) + 0.5 * x * sech2 * du
          na.grad[i] += n.grad[i] * dy.to_f32
        end
      end
    elsif op == OP_ROPE
      na = @nodes[n.a]
      if na.requires_grad
        half = n.cols / 2
        for r in 0...n.rows
          at = r * n.cols
          for p in 0...half
            freq = 1.0 / 10000.0.pow((2 * p).to_f / n.cols.to_f)
            angle = r.to_f * freq
            cs = Math.cos(angle)
            sn = Math.sin(angle)
            dy0 = n.grad[at + p * 2].to_f
            dy1 = n.grad[at + p * 2 + 1].to_f
            na.grad[at + p * 2] += (dy0 * cs + dy1 * sn).to_f32
            na.grad[at + p * 2 + 1] += (-dy0 * sn + dy1 * cs).to_f32
          end
        end
      end
    elsif op == OP_DROPOUT
      na = @nodes[n.a]
      if na.requires_grad
        scale = n.scalar
        for i in 0...n.grad.length
          na.grad[i] += n.grad[i] * scale if n.ids[i] == 1
        end
      end
    elsif op == OP_LAYERNORM
      na = @nodes[n.a]
      if na.requires_grad
        rows = n.rows
        cols = n.cols
        eps = n.scalar.to_f
        for r in 0...rows
          at = r * cols
          total = 0.0
          for c in 0...cols
            total += na.data[at + c].to_f
          end
          mean = total / cols.to_f
          var_sum = 0.0
          dy_sum = 0.0
          dy_y_sum = 0.0
          for c in 0...cols
            d = na.data[at + c].to_f - mean
            var_sum += d * d
            dy = n.grad[at + c].to_f
            dy_sum += dy
            dy_y_sum += dy * n.data[at + c].to_f
          end
          inv = 1.0 / (var_sum / cols.to_f + eps).sqrt
          mean_dy = dy_sum / cols.to_f
          mean_dy_y = dy_y_sum / cols.to_f
          for c in 0...cols
            grad = inv * (n.grad[at + c].to_f - mean_dy - n.data[at + c].to_f * mean_dy_y)
            na.grad[at + c] += grad.to_f32
          end
        end
      end
    elsif op == OP_CROSS_ENTROPY_MASKED
      nl = @nodes[n.a]
      if nl.requires_grad
        rows = nl.rows
        cols = nl.cols
        active = 0
        for r in 0...rows
          active += 1 if n.ids[r] >= 0
        end
        scale = (n.grad[0].to_f / active.to_f).to_f32
        for r in 0...rows
          t = n.ids[r]
          next if t < 0
          at = r * cols
          best = nl.data[at]
          for c in 1...cols
            best = nl.data[at + c] if nl.data[at + c] > best
          end
          denom = 0.0
          for c in 0...cols
            denom += Math.exp(nl.data[at + c] - best).to_f
          end
          for c in 0...cols
            p = (Math.exp(nl.data[at + c] - best).to_f / denom).to_f32
            target = if c == t
              1.0.to_f32
            else
              0.0.to_f32
            end
            nl.grad[at + c] += (p - target) * scale
          end
        end
      end
    end
  end
end

# Dispatch large matrix multiplies to the graphics card (Vulkan / WebGPU).
# Small matrices stay on the CPU to avoid dispatch overhead.
const GPU_MATMUL_MIN = 16_777_216

# out [m, n] = a [m, k] @ b [k, n] on the graphics card (4x4 shared-memory tiles).
def _set_product_gpu(a: Float32[], b: Float32[], out: Float32[], m: Int, k: Int, n: Int)
  gpu for i in 0...m
    for j in 0...n
      let sum: Float32 = 0
      for r in 0...k
        sum += a[i * k + r] * b[r * n + j]
      end
      out[i * n + j] = sum
    end
  end
end

# out [m, k] += a [m, cols] @ b^T [cols, k] on the graphics card (no transpose copy).
def _add_product_gpu_bt(a: Float32[], b: Float32[], out: Float32[], m: Int, cols: Int, k: Int)
  gpu for i in 0...m
    for j in 0...k
      let sum: Float32 = out[i * k + j]
      for c in 0...cols
        sum += a[i * cols + c] * b[j * cols + c]
      end
      out[i * k + j] = sum
    end
  end
end

# out [k, cols] += a^T [k, m] @ b [m, cols] on the graphics card (no transpose copy).
def _add_product_gpu_at(a: Float32[], b: Float32[], out: Float32[], k: Int, m: Int, cols: Int)
  gpu for i in 0...k
    for j in 0...cols
      let sum: Float32 = out[i * cols + j]
      for r in 0...m
        sum += a[r * k + i] * b[r * cols + j]
      end
      out[i * cols + j] = sum
    end
  end
end

# Adds a [m, k] @ b [k, n] to out [m, n], in the order of the memory.
def _add_product(a: Float32[], b: Float32[], out: Float32[], m: Int, k: Int, n: Int)
  parallel for i in 0...m
    row_a = i * k
    row_o = i * n
    for r in 0...k
      x = a[row_a + r]
      row_b = r * n
      for j in 0...n
        out[row_o + j] += x * b[row_b + j]
      end
    end
  end
end

# The columns of a [rows, cols] as rows.
def _turned(a: Float32[], rows: Int, cols: Int) -> Float32[]
  let out: Float32[] = Array.new(rows * cols, 0)
  for r in 0...rows
    at = r * cols
    for c in 0...cols
      out[c * rows + r] = a[at + c]
    end
  end
  out
end

# Safe tanh that saturates cleanly to -1 / +1 without NaN on large inputs.
def _safe_tanh(x: Float) -> Float
  return 1.0 if x > 20.0
  return -1.0 if x < -20.0
  e2 = Math.exp(2.0 * x)
  (e2 - 1.0) / (e2 + 1.0)
end

# Prime-modulus LCG step.
def _lcg_next(s: Int) -> Int
  (s * 1_664_525 + 1_013_904_223) % 2_147_483_647
end

# 32-bit xor-shift-multiply mixer so consecutive seeds produce uncorrelated streams.
def _mix_seed(seed: Int) -> Int
  h = seed & 4_294_967_295
  for _ in 0...2
    h = ((h ^ (h >> 16)) * 73_244_475) & 4_294_967_295
  end
  h = (h ^ (h >> 16)) & 2_147_483_647
  h = 1 if h == 0
  h
end

# Sample one token index from row `row` of logits [*, cols] using temperature
# and optional top-k truncation (`top_k <= 0` skips sorting and runs in O(cols)).
# `temp <= 0` or `top_k == 1` returns greedy argmax.
def sample_logits(data: Float32[], row: Int, cols: Int, temp: Float, top_k: Int, seed: Int) -> Int
  at = row * cols
  if temp <= 0.0 or top_k == 1
    best = 0
    for c in 1...cols
      best = c if data[at + c] > data[at + best]
    end
    return best
  end
  r = _mix_seed(seed).to_f / 2_147_483_647.0
  # Fast O(cols) path when no top-k truncation is requested.
  if top_k <= 0 or top_k >= cols
    best_val = data[at].to_f / temp
    for c in 1...cols
      v = data[at + c].to_f / temp
      best_val = v if v > best_val
    end
    let probs: Float[] = Array.new(cols, 0.0)
    denom = 0.0
    for c in 0...cols
      e = Math.exp(data[at + c].to_f / temp - best_val)
      probs[c] = e
      denom += e
    end
    acc = 0.0
    for c in 0...cols
      acc += probs[c] / denom
      return c if r <= acc
    end
    return cols - 1
  end
  k = top_k
  let order: Int[] = Array.new(cols, 0)
  for c in 0...cols
    order[c] = c
  end
  # Select top-k indices by partial selection sort.
  for i in 0...k
    best_pos = i
    for j in (i + 1)...cols
      best_pos = j if data[at + order[j]] > data[at + order[best_pos]]
    end
    tmp = order[i]
    order[i] = order[best_pos]
    order[best_pos] = tmp
  end
  best_val = data[at + order[0]].to_f / temp
  let probs: Float[] = Array.new(k, 0.0)
  denom = 0.0
  for i in 0...k
    e = Math.exp(data[at + order[i]].to_f / temp - best_val)
    probs[i] = e
    denom += e
  end
  acc = 0.0
  for i in 0...k
    acc += probs[i] / denom
    return order[i] if r <= acc
  end
  order[k - 1]
end

# Sample one token using temperature, optional top-k, and nucleus (top-p) truncation.
# Delegates to the O(cols) fast path of `sample_logits` when `top_p >= 1.0` and no `top_k`.
def sample_top_p(data: Float32[], row: Int, cols: Int, temp: Float, top_k: Int, top_p: Float, seed: Int) -> Int
  assert(cols > 0 and top_p > 0.0 and top_p <= 1.0)
  if temp <= 0.0 or top_k == 1
    return sample_logits(data, row, cols, temp, top_k, seed)
  end
  if top_p >= 1.0 and (top_k <= 0 or top_k >= cols)
    return sample_logits(data, row, cols, temp, 0, seed)
  end
  at = row * cols
  limit = if top_k > 0 and top_k < cols
    top_k
  else
    cols
  end
  let tokens: Int[] = Array.new(cols, 0)
  for c in 0...cols
    tokens[c] = c
  end
  order = tokens.sort_by { |c| -data[at + c] }
  best = data[at + order[0]].to_f / temp
  let probs: Float[] = Array.new(limit, 0.0)
  total = 0.0
  for i in 0...limit
    probs[i] = Math.exp(data[at + order[i]].to_f / temp - best)
    total += probs[i]
  end
  # The likeliest ones, until they have `top_p` of the chances.
  keep = 0
  kept = 0.0
  while keep < limit and kept < top_p * total
    kept += probs[keep]
    keep += 1
  end
  r = _mix_seed(seed).to_f / 2_147_483_647.0 * kept
  sum = 0.0
  for i in 0...keep
    sum += probs[i]
    return order[i] if r <= sum
  end
  order[keep - 1]
end

# Create an empty autograd tape.
def new_tape -> Tape
  Tape.new(nodes: [], params: [])
end

# Random weights, the same for the same seed, in the range of Glorot and Bengio: what
# goes through a matrix keeps about its size, and so do the gradients on the way back.
def rand_weights(rows: Int, cols: Int, seed: Int) -> Float32[]
  scale = 2.0 * (6.0 / (rows + cols).to_f).sqrt
  let out: Float32[] = Array.new(rows * cols, 0)
  s = seed
  for i in 0...out.length
    s = (s * 1664525 + 1013904223) % 2147483647
    u = s.to_f / 2147483647.0 - 0.5
    out[i] = (u * scale).to_f32
  end
  out
end
