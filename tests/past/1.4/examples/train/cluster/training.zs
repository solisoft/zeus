# A training of the small Transformer that several machines share, or that stops and
# goes on later.
import "../data.zs"
import "../optim.zs"
import "../tensor.zs"
import "../transformer.zs"

# The texts of a step, for all the machines together.
const BATCH = 12

struct Training
  model: Transformer
  opt: AdamW
  done: Int

  def count -> Int
    total = 0
    for w in @model.weights
      total += w.length
    end
    total
  end

  # The gradients that come from the texts of the machine `me`, one weight after the
  # other. The sum of those of all the machines is the gradient of the whole batch, and
  # the sum of their results is its loss.
  def step_grads(text: Byte[], me: Int, machines: Int, gradients: Float32[]) -> Float
    loader = TextLoader.new(data: text, seq_len: SEQ, batch_size: BATCH, seed: 42 + @done * 7919)
    batch = loader.next_batch.part(me, machines)
    if batch.batch_size == 0
      for i in 0...gradients.length
        gradients[i] = 0
      end
      return 0.0
    end

    tape = new_tape()
    loss = tape.scale(@model.loss(tape, batch), batch.batch_size.to_f / BATCH.to_f)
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

  # One step of `steps` with the gradients of all the machines.
  def apply_grads(gradients: Float32[], steps: Int)
    tape = new_tape()
    @model.on(tape)
    at = 0
    for p in tape.params
      grad = tape.nodes[p].grad
      for i in 0...grad.length
        grad[i] = gradients[at]
        at += 1
      end
    end
    assert(at == gradients.length)
    clip_grad_norm(tape, 2.0)
    opt = @opt
    opt.done = @done
    opt.lr = cosine_lr(@done, steps, 0.01, 0.001, 20)
    opt.step(tape)
    @done += 1
  end

  # Puts all that it needs to go on in `state`: the weights, the two arrays of AdamW,
  # and the number of steps.
  def give(state: Float32[])
    at = 0
    for part in [@model.weights, @opt.m, @opt.v]
      for one in part
        for x in one
          state[at] = x
          at += 1
        end
      end
    end
    assert(at == state.length - 1)
    state[at] = @done.to_f32
  end

  # Goes on from there.
  def take(state: Float32[])
    at = 0
    for part in [@model.weights, @opt.m, @opt.v]
      for one in part
        for i in 0...one.length
          one[i] = state[at]
          at += 1
        end
      end
    end
    assert(at == state.length - 1)
    @done = state[at].to_i
  end

  def save(path: String)
    let state: Float32[] = Array.new(3 * @count + 1, 0)
    @give(state)
    save_arrays(path, [state])
  end

  def load(path: String)
    let state: Float32[] = Array.new(3 * @count + 1, 0)
    load_arrays(path, [state])
    @take(state)
  end
end

def new_training -> Training
  model = new_transformer(1)
  Training.new(model: model, opt: adamw_for(model.weights, 0.01, 0.01), done: 0)
end
