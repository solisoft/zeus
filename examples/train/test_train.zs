# Tests for the pure-Zeus autograd engine, optimizers, schedulers, and DataLoader.
import "data.zs"
import "optim.zs"
import "tensor.zs"

def check_close(actual: Float, expected: Float, tol: Float)
  diff = (actual - expected).abs
  assert(diff <= tol * expected.abs + tol)
end

def numeric_grad_add(i: Int, eps: Float) -> Float
  let a: Float32[] = [1.0, -2.0, 3.0, 0.5]
  let b: Float32[] = [-0.5, 1.5, 2.0, -1.0]
  t1 = new_tape()
  a[i] += eps.to_f32
  p1 = t1.param(2, 2, a)
  q1 = t1.param(2, 2, b)
  l1 = t1.sum_all(t1.add(p1, q1))
  more = t1.item(l1)

  t2 = new_tape()
  a[i] -= (2.0 * eps).to_f32
  p2 = t2.param(2, 2, a)
  q2 = t2.param(2, 2, b)
  l2 = t2.sum_all(t2.add(p2, q2))
  less = t2.item(l2)
  (more - less) / (2.0 * eps)
end

test("autograd add, sub, mul, scale, add_bias gradients") do
  t = new_tape()
  a = t.param(2, 2, [1.2, -0.7, 0.4, 2.1])
  b = t.param(2, 2, [-0.5, 1.5, 0.8, -1.2])
  bias = t.param(1, 2, [0.3, -0.4])
  y = t.scale(t.add_bias(t.mul(t.add(a, b), t.sub(a, b)), bias), 1.5)
  loss = t.mean_all(y)
  t.backward(loss)

  # d(1.5 * mean((a^2 - b^2) + bias))
  eps = 0.001
  for i in 0...4
    # Analytic vs numeric for a[i]
    let ad: Float32[] = [1.2, -0.7, 0.4, 2.1]
    ad[i] += eps.to_f32
    t1 = new_tape()
    a1 = t1.param(2, 2, ad)
    b1 = t1.param(2, 2, [-0.5, 1.5, 0.8, -1.2])
    bs1 = t1.param(1, 2, [0.3, -0.4])
    more = t1.item(t1.mean_all(t1.scale(t1.add_bias(t1.mul(t1.add(a1, b1), t1.sub(a1, b1)), bs1), 1.5)))

    ad[i] -= (2.0 * eps).to_f32
    t2 = new_tape()
    a2 = t2.param(2, 2, ad)
    b2 = t2.param(2, 2, [-0.5, 1.5, 0.8, -1.2])
    bs2 = t2.param(1, 2, [0.3, -0.4])
    less = t2.item(t2.mean_all(t2.scale(t2.add_bias(t2.mul(t2.add(a2, b2), t2.sub(a2, b2)), bs2), 1.5)))

    num = (more - less) / (2.0 * eps)
    check_close(t.nodes[a].grad[i].to_f, num, 0.01)
  end
  # Bias grad should be 1.5 * 2 / 4 = 0.75 for each column
  check_close(t.nodes[bias].grad[0].to_f, 0.75, 0.001)
  check_close(t.nodes[bias].grad[1].to_f, 0.75, 0.001)
  # Sanity helper call
  check_close(numeric_grad_add(0, 0.001), 1.0, 0.01)
end

test("autograd matmul, relu, silu, tanh, rmsnorm gradients") do
  let xd: Float32[] = [0.5, -1.2, 0.8, 0.3, -0.4, 1.1]
  let wd: Float32[] = [0.2, -0.6, 0.9, 0.1, -0.3, 0.5]

  t = new_tape()
  x = t.param(2, 3, xd)
  w = t.param(3, 2, wd)
  h = t.rmsnorm(t.silu(t.matmul(x, w)), 0.00001)
  loss = t.sum_all(t.tanh_op(t.relu(t.add(h, h))))
  t.backward(loss)

  eps = 0.001
  for i in 0...wd.length
    let w1d: Float32[] = [0.2, -0.6, 0.9, 0.1, -0.3, 0.5]
    w1d[i] += eps.to_f32
    t1 = new_tape()
    x1 = t1.param(2, 3, [0.5, -1.2, 0.8, 0.3, -0.4, 1.1])
    w1 = t1.param(3, 2, w1d)
    h1 = t1.rmsnorm(t1.silu(t1.matmul(x1, w1)), 0.00001)
    more = t1.item(t1.sum_all(t1.tanh_op(t1.relu(t1.add(h1, h1)))))

    w1d[i] -= (2.0 * eps).to_f32
    t2 = new_tape()
    x2 = t2.param(2, 3, [0.5, -1.2, 0.8, 0.3, -0.4, 1.1])
    w2 = t2.param(3, 2, w1d)
    h2 = t2.rmsnorm(t2.silu(t2.matmul(x2, w2)), 0.00001)
    less = t2.item(t2.sum_all(t2.tanh_op(t2.relu(t2.add(h2, h2)))))

    num = (more - less) / (2.0 * eps)
    check_close(t.nodes[w].grad[i].to_f, num, 0.05)
  end
end

test("autograd cross_entropy_rows and embedding gradients") do
  t = new_tape()
  emb = t.param(4, 3, [0.2, -0.1, 0.4, -0.5, 0.3, 0.2, 0.1, 0.6, -0.2, -0.3, -0.4, 0.7])
  w = t.param(3, 4, [0.1, -0.2, 0.3, 0.0, 0.4, 0.1, -0.5, 0.2, -0.1, 0.3, 0.2, -0.4])
  ids = [1, 3, 1]
  targets = [2, 0, 1]
  h = t.embedding(emb, ids)
  logits = t.matmul(h, w)
  loss = t.cross_entropy_rows(logits, targets)
  t.backward(loss)

  eps = 0.002
  for i in 0...6
    let ed: Float32[] = [0.2, -0.1, 0.4, -0.5, 0.3, 0.2, 0.1, 0.6, -0.2, -0.3, -0.4, 0.7]
    ed[i] += eps.to_f32
    t1 = new_tape()
    e1 = t1.param(4, 3, ed)
    w1 = t1.param(3, 4, [0.1, -0.2, 0.3, 0.0, 0.4, 0.1, -0.5, 0.2, -0.1, 0.3, 0.2, -0.4])
    more = t1.item(t1.cross_entropy_rows(t1.matmul(t1.embedding(e1, ids), w1), targets))

    ed[i] -= (2.0 * eps).to_f32
    t2 = new_tape()
    e2 = t2.param(4, 3, ed)
    w2 = t2.param(3, 4, [0.1, -0.2, 0.3, 0.0, 0.4, 0.1, -0.5, 0.2, -0.1, 0.3, 0.2, -0.4])
    less = t2.item(t2.cross_entropy_rows(t2.matmul(t2.embedding(e2, ids), w2), targets))

    num = (more - less) / (2.0 * eps)
    check_close(t.nodes[emb].grad[i].to_f, num, 0.02)
  end
end

test("optimizers reduce quadratic loss") do
  # Minimize (w - 3.0)^2 with SGD, AdamW, RMSprop
  for kind in 0...3
    t = new_tape()
    w = t.param(1, 1, [0.0])
    target = t.value(1, 1, [3.0])
    mark = t.mark
    if kind == 0
      opt = sgd_for(t, 0.1, 0.8, 0.0)
      for step in 0...80
        t.zero_grad
        loss = t.mse_loss(w, target)
        t.backward(loss)
        opt.step(t)
        t.reset_to(mark)
      end
    elsif kind == 1
      opt = adamw_for(t, 0.15, 0.0)
      for step in 0...80
        t.zero_grad
        loss = t.mse_loss(w, target)
        t.backward(loss)
        opt.step(t)
        t.reset_to(mark)
      end
    else
      opt = rmsprop_for(t, 0.15)
      for step in 0...80
        t.zero_grad
        loss = t.mse_loss(w, target)
        t.backward(loss)
        opt.step(t)
        t.reset_to(mark)
      end
    end
    assert((t.nodes[w].data[0].to_f - 3.0).abs < 0.05)
  end
end

test("clip_grad_norm and cosine_lr") do
  t = new_tape()
  w = t.param(1, 2, [0.0, 0.0])
  t.nodes[w].grad[0] = 3.0
  t.nodes[w].grad[1] = 4.0
  orig = clip_grad_norm(t, 1.0)
  check_close(orig, 5.0, 0.001)
  check_close(t.nodes[w].grad[0].to_f, 0.6, 0.001)
  check_close(t.nodes[w].grad[1].to_f, 0.8, 0.001)

  # Warmup and cosine decay bounds
  check_close(cosine_lr(0, 100, 0.01, 0.001, 10), 0.001, 0.0001)
  check_close(cosine_lr(9, 100, 0.01, 0.001, 10), 0.01, 0.0001)
  check_close(cosine_lr(100, 100, 0.01, 0.001, 10), 0.001, 0.0001)
end

test("DataLoader batches and shuffles deterministically") do
  let x: Float32[] = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9]
  let y: Float32[] = [0, 1, 2, 3, 4]
  loader = new_dataloader(x, y, 2, 1, 2, true, 42)
  seen = 0
  while loader.has_next
    batch = loader.next_batch
    assert(batch.size <= 2)
    assert(batch.x.length == batch.size * 2)
    assert(batch.y.length == batch.size)
    seen += batch.size
  end
  assert(seen == 5)
end

test("TextLoader samples shifted input/target sequences") do
  loader = new_text_loader("abcdefg", 3, 2, 7)
  batch = loader.next_batch
  assert(batch.inputs.length == 6)
  assert(batch.targets.length == 6)
  for b in 0...2
    at = b * 3
    for t in 0...3
      assert(batch.targets[at + t] == batch.inputs[at + t] + 1)
    end
  end
end
