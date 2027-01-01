# Teaches a model to play Connect Four, by letting it play against itself.
#
#   zeus run examples/four/learn.zs --native four.bin
import "../train/data.zs"
import "../train/optim.zs"
import "../train/tensor.zs"
import "model.zs"
import "play.zs"

const ROUNDS = 40
const GAMES = 4000

model = new_model()
opt = adamw_for(model.weights, 0.002, 0.0)
dice = new_dice(1)
started = clock()
for round in 0..ROUNDS
  if round % 5 == 0
    arena
      # games that the model has not learnt from
      fresh = self_play(model, 1000, 1_000_000 + round * 1000)
      anyhow = (against(Rival.Anyhow, model, 1, 4000, 1) * 100.0).round(1)
      careful = (against(Rival.Careful, model, 1, 4000, 1) * 100.0).round(1)
      print("#{round * GAMES} games, #{(clock() - started).round(1)} s: error #{error(model, fresh).round(3)}, #{anyhow} % against any move, #{careful} % against the careful player")
    end
  end
  break if round == ROUNDS

  arena
    lessons = self_play(model, GAMES, round * GAMES + 1)
    opt.lr = cosine_lr(round, ROUNDS, 0.002, 0.0001, 0)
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
careful = (against(Rival.Careful, model, 4, 4000, 1) * 100.0).round(1)
print("Looking 4 moves ahead instead of 1: #{careful} % against the careful player")
save_arrays(System.argv[0], model.weights) if System.argv.length > 0
