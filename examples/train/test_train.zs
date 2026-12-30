# Tests of the autograd engine, the optimizers, the schedule and the loaders.
import "data.zs"
import "optim.zs"
import "tensor.zs"

def near(actual: Float, expected: Float, by: Float)
  assert((actual - expected).abs <= by, "#{actual} is not #{expected}")
end

# Numbers from 0.3 to 1.3, of both signs: a small change of one of them does not
# go through the corner of `relu`.
def numbers(count: Int, seed: Int) -> Float32[]
  let out: Float32[] = Array.new(count, 0)
  s = seed * 7_919 + 1
  for i in 0...count
    s = (s * 1_103_515_245 + 12_345) % 2_147_483_648
    x = 0.3 + s.to_f / 2_147_483_648.0
    x = -x if s / 65_536 % 2 == 1
    out[i] = x.to_f32
  end
  out
end

# One number that depends on each element of a tensor in another way.
def weighed(t: Tape, id: Int) -> Int
  node = t.nodes[id]
  t.sum_all(t.mul(id, t.value(node.rows, node.cols, numbers(node.data.length, 99))))
end

# Compares the gradient of every element of every input with what a small change
# of this element does to the loss that `graph` gives.
def check_gradients(shapes: Int[][], graph: Fn(Tape, Int[]) -> Int)
  let data: Float32[][] = []
  for shape in shapes
    data.push(numbers(shape[0] * shape[1], data.length + 1))
  end
  tape = new_tape()
  let ids: Int[] = []
  for k in 0...shapes.length
    ids.push(tape.param(shapes[k][0], shapes[k][1], data[k]))
  end
  tape.backward(graph(tape, ids))

  eps = 0.01
  for k in 0...shapes.length
    for i in 0...data[k].length
      was = data[k][i]
      let losses: Float[] = []
      for change in [eps, -eps]
        data[k][i] = (was.to_f + change).to_f32
        t = new_tape()
        let again: Int[] = []
        for m in 0...shapes.length
          again.push(t.param(shapes[m][0], shapes[m][1], data[m]))
        end
        losses.push(t.item(graph(t, again)))
      end
      data[k][i] = was
      expected = (losses[0] - losses[1]) / (2.0 * eps)
      near(tape.nodes[ids[k]].grad[i].to_f, expected, 0.003 + expected.abs * 0.01)
    end
  end
end

test("gradients of add, add_bias, sub, mul and scale") do
  check_gradients([[2, 3], [2, 3]]) { |t, p| weighed(t, t.add(p[0], p[1])) }
  check_gradients([[2, 3], [1, 3]]) { |t, p| weighed(t, t.add_bias(p[0], p[1])) }
  check_gradients([[2, 3], [2, 3]]) { |t, p| weighed(t, t.sub(p[0], p[1])) }
  check_gradients([[2, 3], [2, 3]]) { |t, p| weighed(t, t.mul(p[0], p[1])) }
  check_gradients([[2, 3]]) { |t, p| weighed(t, t.scale(p[0], -1.5)) }
end

test("gradients of matmul") do
  check_gradients([[2, 3], [3, 4]]) { |t, p| weighed(t, t.matmul(p[0], p[1])) }
  check_gradients([[9, 5], [5, 11]]) { |t, p| weighed(t, t.matmul(p[0], p[1])) }
end

test("gradients of relu, silu, tanh_op and rmsnorm") do
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.relu(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.silu(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.tanh_op(p[0])) }
  check_gradients([[3, 4]]) { |t, p| weighed(t, t.rmsnorm(p[0], 0.00001)) }
end

test("gradients of embedding, sum_all, mean_all and the losses") do
  check_gradients([[4, 3]]) { |t, p| weighed(t, t.embedding(p[0], [1, 3, 1])) }
  check_gradients([[2, 3]]) { |t, p| t.sum_all(p[0]) }
  check_gradients([[2, 3]]) { |t, p| t.mean_all(p[0]) }
  check_gradients([[2, 3], [2, 3]]) { |t, p| t.mse_loss(p[0], p[1]) }
  check_gradients([[3, 4]]) { |t, p| t.cross_entropy_rows(p[0], [2, 0, 1]) }
end

test("a tensor that is used twice gets both gradients") do
  check_gradients([[2, 2]]) { |t, p| weighed(t, t.matmul(p[0], t.add(p[0], p[0]))) }
end

test("tanh_op of a large number is 1") do
  t = new_tape()
  a = t.param(1, 3, [400.0, -400.0, 100000.0])
  y = t.tanh_op(a)
  t.backward(t.sum_all(y))
  assert_eq(t.nodes[y].data, [1.0, -1.0, 1.0])
  assert_eq(t.nodes[a].grad, [0.0, 0.0, 0.0])
end

# The weight 2.0 after a step with each of these gradients.
def after(weights: Float32[][], gradients: Float[], step: Fn(Tape) -> Void) -> Float
  for g in gradients
    t = new_tape()
    w = t.param(1, 1, weights[0])
    t.nodes[w].grad[0] = g.to_f32
    step(t)
  end
  weights[0][0].to_f
end

test("a step of each optimizer, with weight decay") do
  let a: Float32[][] = [[2.0]]
  sgd = sgd_for(a, 0.1, 0.9, 0.1)
  near(after(a, [0.5]) { |t| sgd.step(t) }, 1.93, 0.00001)
  near(after(a, [0.5]) { |t| sgd.step(t) }, 1.7977, 0.00001)

  let b: Float32[][] = [[2.0]]
  adamw = adamw_for(b, 0.1, 0.1)
  near(after(b, [0.5]) { |t| adamw.step(t) }, 1.88, 0.00001)
  near(after(b, [1.0]) { |t| adamw.step(t) }, 1.764682, 0.00001)

  let c: Float32[][] = [[2.0]]
  rmsprop = rmsprop_for(c, 0.1)
  near(after(c, [0.5]) { |t| rmsprop.step(t) }, 1.0, 0.00001)
end

test("clip_grad_norm") do
  t = new_tape()
  a = t.param(1, 1, [0.0])
  b = t.param(1, 1, [0.0])
  t.nodes[a].grad[0] = 3.0
  t.nodes[b].grad[0] = 4.0
  near(clip_grad_norm(t, 10.0), 5.0, 0.00001)
  near(t.nodes[a].grad[0].to_f, 3.0, 0.00001)
  near(clip_grad_norm(t, 1.0), 5.0, 0.00001)
  near(t.nodes[a].grad[0].to_f, 0.6, 0.00001)
  near(t.nodes[b].grad[0].to_f, 0.8, 0.00001)
end

test("cosine_lr warms up, then follows a cosine") do
  near(cosine_lr(0, 110, 0.01, 0.001, 10), 0.001, 0.0000001)
  near(cosine_lr(9, 110, 0.01, 0.001, 10), 0.01, 0.0000001)
  near(cosine_lr(35, 110, 0.01, 0.001, 10), 0.008681981, 0.0000001)
  near(cosine_lr(60, 110, 0.01, 0.001, 10), 0.0055, 0.0000001)
  near(cosine_lr(110, 110, 0.01, 0.001, 10), 0.001, 0.0000001)
end

# The first number of each sample of an epoch. The others say if the sample is whole.
def epoch(given: DataLoader) -> Int[]
  loader = given
  let seen: Int[] = []
  loader.reset
  while loader.has_next
    batch = loader.next_batch
    assert_eq(batch.x.length, batch.size * 2)
    assert_eq(batch.y.length, batch.size)
    for i in 0...batch.size
      assert_eq(batch.x[i * 2 + 1], batch.x[i * 2] * 10)
      assert_eq(batch.y[i], batch.x[i * 2] * 100)
      seen.push(batch.x[i * 2].to_i)
    end
  end
  seen
end

test("DataLoader gives each sample once, and shuffles in the same way for the same seed") do
  let x: Float32[] = []
  let y: Float32[] = []
  let all: Int[] = []
  for i in 0...11
    x.push(i.to_f32)
    x.push((i * 10).to_f32)
    y.push((i * 100).to_f32)
    all.push(i)
  end
  assert_eq(epoch(new_dataloader(x, y, 2, 1, 4, false, 42)), all)
  first = epoch(new_dataloader(x, y, 2, 1, 4, true, 42))
  assert(first != all)
  assert_eq(first.sort, all)
  assert_eq(epoch(new_dataloader(x, y, 2, 1, 4, true, 42)), first)
  assert(epoch(new_dataloader(x, y, 2, 1, 4, true, 43)) != first)
end

test("TextLoader gives each text and the same one character later") do
  loader = new_text_loader("abcdefg", 3, 2, 7)
  batch = loader.next_batch
  assert_eq(batch.inputs.length, 6)
  assert_eq(batch.targets.length, 6)
  for i in 0...6
    assert_eq(batch.targets[i], batch.inputs[i] + 1)
    assert_eq(batch.inputs[i], batch.inputs[i / 3 * 3] + i % 3)
  end
end
