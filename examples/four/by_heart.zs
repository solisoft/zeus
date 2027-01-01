# What happens when a model sees the same games again and again: it learns them by heart. The
# error on these games goes down all the time, and the one on other games goes up again.
#
#   zeus run examples/four/by_heart.zs --native four.bin
import "../train/data.zs"
import "../train/optim.zs"
import "../train/tensor.zs"
import "model.zs"
import "play.zs"

# the games are those of a model that plays well, so that they mean something
teacher = new_model()
load_arrays(System.argv[0], teacher.weights)
lessons = self_play(teacher, 1000, 1)
others = self_play(teacher, 4000, 1_000_000)
nothing = (others.ends.map { |one| one * one }.sum / others.ends.length).sqrt
print("#{lessons.boards.length} boards to learn from, #{others.boards.length} others. To say 0 each time is an error of #{nothing.round(3)}")

model = new_model()
opt = adamw_for(model.weights, 0.001, 0.0)
dice = new_dice(1)
shown = 1
for pass in 1..64
  for step in 0...lessons.boards.length / BATCH
    arena
      batch = some_of(lessons, dice)
      tape = new_tape()
      said = model.predict(tape, tape.value(BATCH, INPUTS, batch.x))
      tape.backward(tape.mse_loss(said, tape.value(BATCH, 1, batch.y)))
      opt.step(tape)
    end
  end
  next if pass != shown

  shown *= 2
  careful = against(Rival.Careful, model, 1, 4000, 1) * 100.0
  print("#{pass} times: error #{error(model, lessons).round(3)} on its games, #{error(model, others).round(3)} on others, #{careful.round(1)} % against the careful player")
end
