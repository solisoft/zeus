# Trains a small Transformer on the tokens of a text, and lets it write.
#
#   zeus run examples/train/train_bpe_lm.zs
#   zeus run examples/train/train_bpe_lm.zs README.md 300 "Zeus " training.bin
#
# With a file as the last argument, it saves the training there, and goes on from there
# the next time. Give it the same text and the same number of steps.
import "bpe_lm.zs"
import "data.zs"

const TARGET_VOCAB = 320

given = System.argv
text_path = "www/content/specification.md"
text_path = given[0] if given.length > 0
steps = 600
steps = given[1].to_i if given.length > 1
prompt = "A "
prompt = given[2] if given.length > 2
saved = ""
saved = given[3] if given.length > 3

# The tokenizer does not see the end of the text either.
parts = split_text(File.read(text_path), 0.15)
goes_on = saved != "" and File.exists(saved)
training = if goes_on
  load_bpe_training(saved, parts[0])
else
  new_bpe_training(parts[0], TARGET_VOCAB)
end
train_ids = training.loader.data
val_ids = training.tok.encode(parts[1])
ratio = parts[0].bytesize.to_f / train_ids.length.to_f
print("#{training.tok.vocab_size} tokens: #{parts[0].bytesize} bytes to train on are #{train_ids.length} tokens (#{ratio.round(2)} bytes each)")
print("a table of how often each token comes: loss #{frequency_loss(train_ids, val_ids, training.tok.vocab_size).round(3)} on the #{val_ids.length} tokens kept aside")
print("goes on after step #{training.done}") if goes_on

while training.done < steps
  loss = training.step(steps)
  if training.done == 1 or training.done % 100 == 0 or training.done == steps
    val = training.check(val_ids)
    print("step #{training.done}: loss #{loss.round(3)}, kept aside #{val.round(3)} (perplexity #{Math.exp(val).round(1)})")
    training.save(saved) if saved != ""
  end
end

training.use_best
print("best loss on the part kept aside: #{training.best_loss.round(3)} (perplexity #{Math.exp(training.best_loss).round(1)})")
print(training.model.generate(training.tok, prompt, 24, 0.85, 16, 0.9, 7))
