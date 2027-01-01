# The model in a page, where somebody plays against it: https://zeus.solisoft.net/blog/train-a-model
#
#   zeus build examples/four/duel.zs --wasm -o www/public/js/zeus/duel.js
#
# A page has no files, so JavaScript reads the weights and gives them to `teach`. In all of these,
# `played` has the columns of both players, in the order of the game.
import "board.zs"
import "model.zs"
import "play.zs"

# One that has learned nothing, and one that waits for its weights.
keep fresh = new_model()
keep player = new_model()

# `weights` is what `save_arrays` wrote.
export def teach(weights: Float32[])
  size = 0
  for part in player.weights
    size += part.length
  end
  throw "this model has #{size} weights, and not #{weights.length}" if weights.length != size

  at = 0
  for part in player.weights
    for i in 0...part.length
      part[i] = weights[at + i]
    end
    at += part.length
  end
end

# The column to play, looking `further` moves ahead, or -1 when the game is over.
export def answer(played: Int[], further: Int, trained: Bool) -> Int
  board = replay(played)
  return -1 if board.lost?
  return best_move(player, board, further) if trained

  best_move(fresh, board, further)
end

# What the model thinks of the board for whoever plays now, from -1, lost, to 1, won.
export def judge(played: Int[], trained: Bool) -> Float
  board = replay(played)
  return -1.0 if board.lost?
  return player.judge(board) if trained

  fresh.judge(board)
end

# The places of the line that ends the game, as `column * 7 + row`, or none.
export def won(played: Int[]) -> Int[]
  line = replay(played).line
  let places: Int[] = []
  for place in 0...COLUMNS * 7
    places.push(place) if line >> place & 1 == 1
  end
  places
end
