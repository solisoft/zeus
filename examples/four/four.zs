# The trained model as a library, for an application to call.
#
#   zeus build examples/four/four.zs --lib
import "../train/data.zs"
import "board.zs"
import "model.zs"
import "play.zs"

def _trained(path: String) -> Model
  model = new_model()
  load_arrays(path, model.weights)
  model
end

# Read at the first call, and kept for the next ones.
keep player = _trained("four.bin")

# The column to play, from 0 to 6, after these ones: `played` has the columns of both players, in
# the order of the game. -1 when the game is over.
export def answer(played: Int[]) -> Int
  board = new_board()
  for column in played
    throw "no stone can go in column #{column}" if !column.between?(0, COLUMNS - 1) or !board.open?(column)

    board = board.drop(column)
    return -1 if board.lost?
  end
  best_move(player, board, 4)
end
