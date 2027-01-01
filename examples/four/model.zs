# The model: it looks at a board and says how good it is for whoever plays now, from -1, lost, to
# 1, won.
import "../train/tensor.zs"
import "board.zs"

# An input for each bit of each player, 1 where there is a stone.
const INPUTS = 98
const HIDDEN = 64

struct Model
  w1: Float32[]
  b1: Float32[]
  w2: Float32[]
  b2: Float32[]

  # In the order in which `predict` gives them to a tape.
  def weights -> Float32[][]
    [@w1, @b1, @w2, @b2]
  end

  # From the inputs of several boards, [count, INPUTS], to what each is worth, [count, 1].
  def predict(tape: Tape, x: Int) -> Int
    w1 = tape.param(INPUTS, HIDDEN, @w1)
    b1 = tape.param(1, HIDDEN, @b1)
    w2 = tape.param(HIDDEN, 1, @w2)
    b2 = tape.param(1, 1, @b2)
    h = tape.relu(tape.add_bias(tape.matmul(x, w1), b1))
    tape.tanh_op(tape.add_bias(tape.matmul(h, w2), b2))
  end

  # The same for one board and without a tape, to play. Most inputs are 0: only the stones count.
  def judge(board: Board) -> Float
    h = @b1.slice(0, HIDDEN)
    for place in 0...INPUTS
      stones = board.mine >> place
      stones = board.theirs >> place - 49 if place > 48
      next if stones & 1 == 0

      for j in 0...HIDDEN
        h[j] += @w1[place * HIDDEN + j]
      end
    end
    total = @b2[0]
    for j in 0...HIDDEN
      total += h[j] * @w2[j] if h[j] > 0
    end
    Math.tanh(total.to_f)
  end
end

def new_model -> Model
  Model.new(
    w1: rand_weights(INPUTS, HIDDEN, 11),
    b1: Array.new(HIDDEN, 0),
    w2: rand_weights(HIDDEN, 1, 29),
    b2: Array.new(1, 0)
  )
end

# The inputs of a board, written in `x` from `at` on.
def see(board: Board, x: Float32[], at: Int)
  for bit in 0..48
    x[at + bit] = 1 if board.mine >> bit & 1 == 1
    x[at + 49 + bit] = 1 if board.theirs >> bit & 1 == 1
  end
end
