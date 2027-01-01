# The rules of the game, and that the model learns what it should.
import "../train/optim.zs"
import "../train/tensor.zs"
import "board.zs"
import "model.zs"
import "play.zs"

# What `look` finds, without leaving anything out.
def _plain(model: Model, board: Board, further: Int) -> Float
  return -1.0 - further if board.lost?
  return model.judge(board) if further == 0

  best = -100.0
  for column in moves(board)
    best = [best, 0.0 - _plain(model, board.drop(column), further - 1)].max
  end
  if best == -100.0
    0.0
  else
    best
  end
end

describe("a board") do
  test("knows the 69 lines of four, and no other four places in a row of bits") do
    lines = 0
    for column in 0...COLUMNS
      for row in 0...ROWS
        for way in [[0, 1], [1, 0], [1, 1], [1, -1]]
          let line = 0
          inside = true
          for i in 0..3
            c = column + way[0] * i
            r = row + way[1] * i
            inside = false if c >= COLUMNS or r < 0 or r >= ROWS
            line = line | 1 << c * 7 + r if inside
          end
          next unless inside

          lines += 1
          assert(Board.new(mine: 0, theirs: line).lost?)
          assert_eq(Board.new(mine: 0, theirs: line).line, line)
          assert(!Board.new(mine: line, theirs: 0).lost?)
          # without one of its places it is not a line any more
          assert(!Board.new(mine: 0, theirs: line & line - 1).lost?)
        end
      end
    end
    assert_eq(lines, 69)
  end

  test("does not see a line that goes on from a column to the next one") do
    # the top three places of a column, and the lowest one of the next
    assert(!Board.new(mine: 0, theirs: 0b111000 | 1 << 7).lost?)
  end

  test("fills a column from the bottom, and the players take turns") do
    board = new_board()
    for i in 0...ROWS
      assert(board.open?(3))
      board = board.drop(3)
      assert_eq(board.stones, i + 1)
    end
    assert(!board.open?(3))
    assert(!board.lost?)
    assert_eq(moves(board), [0, 1, 2, 4, 5, 6])
    assert_eq(board.mine, 0b010101 << 21)
    assert_eq(board.theirs, 0b101010 << 21)
  end
end

describe("the careful player") do
  test("wins when it can, and stops a line when it cannot") do
    dice = new_dice(3)
    for seed in 1..20
      # three in a row for whoever plays now, then for the other
      assert_eq(careful_move(Board.new(mine: 0b111, theirs: 0), dice), 0)
      assert_eq(careful_move(Board.new(mine: 0, theirs: 0b111), dice), 0)
      assert_eq(careful_move(Board.new(mine: 0b111 << 14, theirs: 0b111), dice), 2)
    end
  end
end

describe("the model") do
  test("says the same of a board with a tape and without") do
    model = new_model()
    lessons = self_play(model, 20, 1)
    count = lessons.boards.length
    let x: Float32[] = Array.new(count * INPUTS, 0)
    for i in 0...count
      see(lessons.boards[i], x, i * INPUTS)
    end
    tape = new_tape()
    said = tape.nodes[model.predict(tape, tape.value(count, INPUTS, x))].data
    for i in 0...count
      assert((said[i].to_f - model.judge(lessons.boards[i])).abs < 0.0001)
    end
  end

  test("plays a game again from its columns, and refuses one that cannot be") do
    assert_eq(replay([3, 3, 2, 2]).mine, 1 << 21 | 1 << 14)
    assert_eq(replay([3, 3, 2, 2]).theirs, 1 << 22 | 1 << 15)
    for wrong in [[7], [-1], [0, 0, 0, 0, 0, 0, 0]]
      assert_raises("no stone can go") { replay(wrong) }
    end
  end

  test("finds a win that takes three moves, when it looks that far") do
    model = new_model()
    # two stones side by side with room on both sides: a third one cannot be stopped
    trap = new_board().drop(3).drop(3).drop(2).drop(2)
    assert([1, 4].include?(best_move(model, trap, 4)))
    # a line to finish comes before all the rest, however far it looks
    for further in 1..5
      assert([0, 4].include?(best_move(model, trap.drop(1).drop(6), further)))
    end
  end

  test("finds the same when it leaves out what cannot matter") do
    model = new_model()
    for board in self_play(model, 3, 5).boards
      next if moves(board).empty?

      assert((look(model, board, 3, -100.0, 100.0) - _plain(model, board, 3)).abs < 0.0000001)
    end
  end

  test("learns from games that end as they should") do
    lessons = self_play(new_model(), 200, 1)
    won = 0
    for i in 0...lessons.boards.length
      board = lessons.boards[i]
      assert(!board.lost?)
      last = i + 1 == lessons.boards.length or lessons.boards[i + 1].stones == 0
      # whoever plays the last stone wins, and the other one loses
      assert(lessons.ends[i] >= 0) if last
      won += 1 if last and lessons.ends[i] == 1
      assert_eq(lessons.ends[i + 1], 0 - lessons.ends[i]) unless last
    end
    assert(won > 150)
  end

  test("plays better after a few games") do
    model = new_model()
    opt = adamw_for(model.weights, 0.002, 0.0)
    dice = new_dice(1)
    before = against(Rival.Careful, model, 1, 1000, 1)
    for round in 0..3
      arena
        lessons = self_play(model, 2000, round * 2000 + 1)
        for step in 0...lessons.boards.length / BATCH
          arena
            batch = some_of(lessons, dice)
            tape = new_tape()
            said = model.predict(tape, tape.value(BATCH, INPUTS, batch.x))
            tape.backward(tape.mse_loss(said, tape.value(BATCH, 1, batch.y)))
            opt.step(tape)
          end
        end
      end
    end
    assert(against(Rival.Careful, model, 1, 1000, 1) > before + 0.1)
  end
end
