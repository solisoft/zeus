# Connect Four: seven columns of six places, and four in a line to win.
#
# A board is two numbers, one for the stones of each player. Each place is a bit: seven for a
# column, from the bottom up, and the seventh is always 0, so that no line goes on from the top of
# a column to the next one.
const COLUMNS = 7
const ROWS = 6
const PLACES = 42

struct Board
  # the stones of whoever plays now, and those of the other
  mine: Int
  theirs: Int

  def open?(column: Int) -> Bool
    (@mine | @theirs) >> (column * 7 + ROWS - 1) & 1 == 0
  end

  # The board after a stone in that column. The other one plays now, so the two numbers change places.
  def drop(column: Int) -> Board
    all = @mine | @theirs
    # adding 1 at the bottom of a column sets its first empty bit
    stone = (all + (1 << column * 7) | all) ^ all
    Board.new(mine: @theirs, theirs: @mine | stone)
  end

  # Whether the last stone made a line: whoever plays now has lost.
  def lost? -> Bool
    self.line != 0
  end

  # The places of that line, a bit for each, or 0.
  def line -> Int
    # from a place to the next one: up, across, and the two diagonals
    for way in [1, 7, 6, 8]
      pairs = @theirs & @theirs >> way
      starts = pairs & pairs >> 2 * way
      return starts | starts << way | starts << 2 * way | starts << 3 * way if starts != 0
    end
    0
  end

  def stones -> Int
    count = 0
    left = @mine | @theirs
    while left != 0
      left = left & left - 1
      count += 1
    end
    count
  end
end

def new_board -> Board
  Board.new(mine: 0, theirs: 0)
end

# The columns that are not full.
def moves(board: Board) -> Int[]
  let open: Int[] = []
  for column in 0...COLUMNS
    open.push(column) if board.open?(column)
  end
  open
end
