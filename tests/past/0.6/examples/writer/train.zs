# Finds the weights of the model from a text:
#
#   zeus run examples/writer/train.zs --native TEXT.txt WEIGHTS.bin STEPS
import "error.zs"
import "learn.zs"
import "model.zs"

assert(System.argv.length == 3)
text = letters_of(File.read(System.argv[0]))
count = int(System.argv[2])
model = fresh()
steps = steps_for(model)
did = empty()
mean = 5.0
start = clock()
for step in 0...count
  arena
    # Slow at first, then fast, then slower and slower.
    rate = 0.002 * [(step + 1) / 100.0, 1.0].min * (0.55 + 0.45 * Math.cos(Math.pi * step / count))
    error = error_on(model, text, places_in(text), did)
    steps.move(model, did, rate)
    mean = mean * 0.98 + error * 0.02
    print(step + 1, mean.round(3), (clock() - start).round(1), "s") if (step + 1) % 100 == 0
  end
end
save(model, System.argv[1])
