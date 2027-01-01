# Games of Connect Four: of the model against itself, to learn from, and against others, to know how
# well it plays.
import "board.zs"
import "model.zs"

# A number from 0 to `limit` - 1. An array holds the state, so that it changes for the caller too.
def below(dice: Int[], limit: Int) -> Int
  dice[0] = dice[0] * 48_271 % 2_147_483_647
  dice[0] / 7 % limit
end

def new_dice(seed: Int) -> Int[]
  dice = [seed * 7919 % 2_147_483_646 + 1]
  for i in 1..3
    below(dice, 2)
  end
  dice
end

# The board after these columns, of both players in the order of the game.
def replay(played: Int[]) -> Board
  board = new_board()
  for column in played
    throw "no stone can go in column #{column}" if !column.between?(0, COLUMNS - 1) or !board.open?(column)

    board = board.drop(column)
  end
  board
end

# The move after which the other player is worst off, as the model judges it `further` moves later.
# With 1, it judges the boards that come right after each move.
def best_move(model: Model, board: Board, further: Int) -> Int
  best = -1
  top = -100.0
  for column in moves(board)
    worth = 0.0 - look(model, board.drop(column), further - 1, -100.0, 0.0 - top)
    if worth > top
      top = worth
      best = column
    end
  end
  best
end

# What a board is worth for whoever plays now, when both play their best for `further` moves and the
# model judges where they end. `low` and `high` are what the two can already have elsewhere: above
# `high`, the other player would not come here, so the rest does not matter.
def look(model: Model, board: Board, further: Int, low: Float, high: Float) -> Float
  # a loss is worse than all that the model can say, and a loss that comes soon is the worst
  return -1.0 - further if board.lost?
  return model.judge(board) if further == 0

  best = low
  open = moves(board)
  return 0.0 if open.empty?

  for column in open
    worth = 0.0 - look(model, board.drop(column), further - 1, 0.0 - high, 0.0 - best)
    best = worth if worth > best
    break if best >= high
  end
  best
end

def any_move(board: Board, dice: Int[]) -> Int
  open = moves(board)
  open[below(dice, open.length)]
end

# A careful player who knows no more than the rules: wins when it can, else stops a line, else
# plays anywhere.
def careful_move(board: Board, dice: Int[]) -> Int
  open = moves(board)
  for column in open
    return column if board.drop(column).lost?
  end
  # where the other one would win
  other = Board.new(mine: board.theirs, theirs: board.mine)
  for column in open
    return column if other.drop(column).lost?
  end
  open[below(dice, open.length)]
end

# What was seen in some games: each board, and how the game ended for whoever played there.
struct Lessons
  boards: Board[]
  ends: Float32[]
end

# The model plays against itself. One move in six is played at random, or all the games would be the
# same one.
def self_play(model: Model, games: Int, seed: Int) -> Lessons
  let boards: Board[] = Array.new(games * PLACES, new_board())
  let ends: Float32[] = Array.new(games * PLACES, 0)
  let lengths: Int[] = Array.new(games, 0)
  parallel for game in 0...games
    dice = new_dice(seed + game)
    board = new_board()
    let seen: Board[] = []
    while seen.length < PLACES and !board.lost?
      seen.push(board)
      column = any_move(board, dice)
      column = best_move(model, board, 1) if seen.length > 2 and below(dice, 6) > 0
      board = board.drop(column)
    end
    # the last to play has won, unless the board is full
    let worth: Float32 = 0
    worth = 1 if board.lost?
    for i in 0...PLACES
      next if i >= seen.length

      boards[game * PLACES + i] = seen[i]
      ends[game * PLACES + i] = if (seen.length - i) % 2 == 1
        worth
      else
        0 - worth
      end
    end
    lengths[game] = seen.length
  end
  lessons = Lessons.new(boards: [], ends: [])
  for game in 0...games
    for i in game * PLACES...game * PLACES + lengths[game]
      lessons.boards.push(boards[i])
      lessons.ends.push(ends[i])
    end
  end
  lessons
end

# How many boards the model sees before each change of its weights.
const BATCH = 512

# Boards taken at random: [BATCH, INPUTS] in `x`, and how their games ended in `y`.
struct Sample
  x: Float32[]
  y: Float32[]
end

def some_of(lessons: Lessons, dice: Int[]) -> Sample
  batch = Sample.new(x: Array.new(BATCH * INPUTS, 0), y: Array.new(BATCH, 0))
  for i in 0...BATCH
    pick = below(dice, lessons.boards.length)
    see(lessons.boards[pick], batch.x, i * INPUTS)
    batch.y[i] = lessons.ends[pick]
  end
  batch
end

# How far the model is from the ends of these games, on average.
def error(model: Model, lessons: Lessons) -> Float
  total = 0.0
  parallel for i in 0...lessons.boards.length
    gap = model.judge(lessons.boards[i]) - lessons.ends[i].to_f
    total += gap * gap
  end
  (total / lessons.boards.length).sqrt
end

# Who the model plays against.
enum Rival
  Anyhow
  Careful
end

# What part of the points the model takes when it looks `further` moves ahead: 1 for a game it wins,
# and a half for a draw. It begins every other game.
def against(rival: Rival, model: Model, further: Int, games: Int, seed: Int) -> Float
  points = 0.0
  parallel for game in 0...games
    dice = new_dice(seed + game)
    board = new_board()
    turn = game % 2
    count = 0
    while count < PLACES and !board.lost?
      column = -1
      if turn == 0
        column = best_move(model, board, further)
      else
        column = match rival
          Rival.Anyhow => any_move(board, dice)
          Rival.Careful => careful_move(board, dice)
        end
      end
      board = board.drop(column)
      turn = 1 - turn
      count += 1
    end
    if !board.lost?
      points += 0.5
    elsif turn == 1
      points += 1.0
    end
  end
  points / games
end
