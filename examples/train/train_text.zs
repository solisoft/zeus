# Trains the small Transformer on a sentence, or on a file, and lets it write.
#
#   zeus run examples/train/train_text.zs
#   zeus run examples/train/train_text.zs README.md 2000 "The "
import "data.zs"
import "optim.zs"
import "tensor.zs"
import "transformer.zs"

given = System.argv
text = "zeus builds fast native code with arenas and types. "
text = File.read(given[0]) if given.length > 0
steps = 250
steps = given[1].to_i if given.length > 1
start = "zeus builds "
start = given[2] if given.length > 2

loader = new_text_loader(text, SEQ, 4, 42)
model = new_transformer(1)
opt = adamw_for(model.weights, 0.01, 0.01)
for step in 0...steps
  arena
    tape = new_tape()
    loss = model.loss(tape, loader.next_batch)
    tape.backward(loss)
    clip_grad_norm(tape, 2.0)
    opt.lr = cosine_lr(step, steps, 0.01, 0.001, 20)
    opt.step(tape)
    print("step #{step}: loss #{tape.item(loss).round(4)}") if step % 50 == 0 or step == steps - 1
  end
end
print(model.write(start, 40))
