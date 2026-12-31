import "../data.zs"
import "../optim.zs"
import "../tensor.zs"
import "../transformer.zs"
import "training.zs"

def _text -> Byte[]
  "a small text, to learn from and to forget".bytes
end

test("the parts of three machines make the whole step") do
  training = new_training()
  n = training.count
  let whole: Float32[] = Array.new(n, 0)
  loss = training.step_grads(_text(), 0, 1, whole)
  let sum: Float32[] = Array.new(n, 0)
  for me in 0...3
    let part: Float32[] = Array.new(n, 0)
    loss -= training.step_grads(_text(), me, 3, part)
    for i in 0...n
      sum[i] += part[i]
    end
  end
  assert(loss.abs < 0.00001)
  far = 0.0
  for i in 0...n
    far = [far, (sum[i] - whole[i]).to_f.abs].max
  end
  assert(far < 0.000001, "a gradient is #{far} away")
end

test("a machine without a text adds nothing") do
  training = new_training()
  let part: Float32[] = Array.new(training.count, 1)
  assert_eq(training.step_grads(_text(), 20, 21, part), 0.0)
  assert(part.all? { |g| g == 0.0 })
end

test("a training that stops goes on as if it had not") do
  path = "#{getenv("TMPDIR") ?? "."}/zeus-training-#{(clock() * 1_000_000.0).to_i}.bin"
  let states: Float32[][] = []
  for stops in [false, true]
    training = new_training()
    let gradients: Float32[] = Array.new(training.count, 0)
    for step in 0...6
      if stops and step == 3
        training.save(path)
        training = new_training()
        training.load(path)
        File.delete(path)
      end
      training.step_grads(_text(), 0, 1, gradients)
      training.apply_grads(gradients, 6)
    end
    assert_eq(training.done, 6)
    let state: Float32[] = Array.new(3 * training.count + 1, 0)
    training.give(state)
    states.push(state)
  end
  assert(states[0] == states[1])
end

test("its steps are those of a tape and an optimizer") do
  training = new_training()
  model = new_transformer(1)
  opt = adamw_for(model.weights, 0.01, 0.01)
  let gradients: Float32[] = Array.new(training.count, 0)
  for step in 0...3
    loss = training.step_grads(_text(), 0, 1, gradients)
    training.apply_grads(gradients, 30)

    loader = TextLoader.new(data: _text(), seq_len: SEQ, batch_size: BATCH, seed: 42 + step * 7919)
    tape = new_tape()
    plain = model.loss(tape, loader.next_batch)
    tape.backward(plain)
    clip_grad_norm(tape, 2.0)
    opt.lr = cosine_lr(step, 30, 0.01, 0.001, 20)
    opt.step(tape)
    assert((tape.item(plain) - loss).abs < 0.00001)
  end
  ours = training.model.weights
  for k in 0...ours.length
    assert(ours[k] == model.weights[k])
  end
end
