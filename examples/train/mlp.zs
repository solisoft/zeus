# A network of two layers, small enough for XOR: `train.zs` trains it alone, and
# `cluster_worker.zs` on several machines.
import "tensor.zs"

const HIDDEN = 8

struct Mlp
  w1: Float32[]
  b1: Float32[]
  w2: Float32[]
  b2: Float32[]

  # In the order in which `predict` gives them to a tape.
  def weights -> Float32[][]
    [@w1, @b1, @w2, @b2]
  end

  # From [count, 2] to [count, 1].
  def predict(tape: Tape, x: Int) -> Int
    w1 = tape.param(2, HIDDEN, @w1)
    b1 = tape.param(1, HIDDEN, @b1)
    w2 = tape.param(HIDDEN, 1, @w2)
    b2 = tape.param(1, 1, @b2)
    h = tape.tanh_op(tape.add_bias(tape.matmul(x, w1), b1))
    tape.add_bias(tape.matmul(h, w2), b2)
  end
end

def new_mlp -> Mlp
  Mlp.new(
    w1: rand_weights(2, HIDDEN, 11),
    b1: Array.new(HIDDEN, 0),
    w2: rand_weights(HIDDEN, 1, 29),
    b2: Array.new(1, 0)
  )
end
