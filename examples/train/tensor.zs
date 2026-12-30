# A reverse-mode autograd engine on Float32 tensors, in pure Zeus.
#
# Usage:
#   tape = new_tape()
#   w = tape.param(2, 4, init_data)
#   x = tape.value(8, 2, batch_x)
#   y = tape.matmul(x, w)
#   loss = tape.mse_loss(y, target)
#   tape.backward(loss)
#
# Put each training step inside an `arena` to free intermediate tensors, or call
# `tape.reset_to(mark)` to keep only parameters between steps.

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

  # Register a trainable parameter tensor (rows x cols).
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

  # Record the number of nodes so intermediates can be dropped after a step.
  def mark -> Int
    @nodes.length
  end

  # Drop all nodes recorded after `keep` (preserving parameters created before it).
  def reset_to(keep: Int)
    assert(keep >= 0 and keep <= @nodes.length)
    while @nodes.length > keep
      @nodes.pop
    end
  end

  # Return the scalar float value of a 1x1 node.
  def item(id: Int) -> Float
    assert(@nodes[id].data.length == 1)
    @nodes[id].data[0].to_f
  end

  # Zero gradients on all parameters.
  def zero_grad
    for p in @params
      g = @nodes[p].grad
      for i in 0...g.length
        g[i] = 0
      end
    end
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
    parallel for i in 0...m
      row_a = i * k
      row_o = i * n
      for r in 0...k
        x = na.data[row_a + r]
        row_b = r * n
        for j in 0...n
          out[row_o + j] += x * nb.data[row_b + j]
        end
      end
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
      e2 = Math.exp(2.0 * x.to_f)
      out[i] = ((e2 - 1.0) / (e2 + 1.0)).to_f32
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
      if na.requires_grad
        ga = na.grad
        nbd = nb.data
        ng = n.grad
        parallel for i in 0...m
          row_o = i * cols
          row_a = i * k
          for r in 0...k
            sum = 0.0
            row_b = r * cols
            for j in 0...cols
              sum += (ng[row_o + j] * nbd[row_b + j]).to_f
            end
            ga[row_a + r] += sum.to_f32
          end
        end
      end
      if nb.requires_grad
        gb = nb.grad
        nad = na.data
        ng = n.grad
        parallel for r in 0...k
          row_b = r * cols
          for j in 0...cols
            sum = 0.0
            for i in 0...m
              sum += (nad[i * k + r] * ng[i * cols + j]).to_f
            end
            gb[row_b + j] += sum.to_f32
          end
        end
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
    end
  end
end

# Create an empty autograd tape.
def new_tape -> Tape
  Tape.new(nodes: [], params: [])
end

# Xavier/Glorot-like random initialization using a deterministic seed.
def rand_weights(rows: Int, cols: Int, seed: Int) -> Float32[]
  scale = (1.0 / (rows + cols).to_f.sqrt) * 2.0
  let out: Float32[] = Array.new(rows * cols, 0)
  s = seed
  for i in 0...out.length
    s = (s * 1664525 + 1013904223) % 2147483647
    u = s.to_f / 2147483647.0 - 0.5
    out[i] = (u * scale).to_f32
  end
  out
end
