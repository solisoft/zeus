# Tests of the training on tokens: what it measures, and that it goes on from a file as
# if it had not stopped.
import "bpe_lm.zs"
import "data.zs"

const TEXT = "zeus builds fast native code. arenas free the memory of a step, and types say what a function takes. "

def some_training -> BpeTraining
  new_bpe_training(TEXT + TEXT, 280)
end

def some_path(name: String) -> String
  "#{getenv("TMPDIR") ?? "."}/zeus-bpe-lm-#{name}-#{(clock() * 1_000_000.0).to_i}.bin"
end

test("a training that goes on from a file gives the same weights") do
  whole = some_training()
  val = whole.tok.encode("types say what a step takes, and arenas build the code.")
  for _ in 0...4
    whole.step(8)
  end
  whole.check(val)
  path = some_path("goes-on")
  whole.save(path)
  again = load_bpe_training(path, TEXT + TEXT)
  File.delete(path)
  assert(not File.exists("#{path}.part"))
  assert_eq(again.done, 4)
  assert_eq(again.best_loss, whole.best_loss)

  for _ in 0...4
    assert_eq(again.step(8), whole.step(8))
  end
  whole_weights = whole.model.weights
  again_weights = again.model.weights
  for k in 0...whole_weights.length
    assert_eq(again_weights[k], whole_weights[k])
    assert_eq(again.best[k], whole.best[k])
    assert(again.best[k] != whole_weights[k])
  end
end

test("a step reads ACCUM_STEPS batches") do
  training = some_training()
  other = new_token_loader(training.loader.data, SEQ, MICRO_BATCH, 42)
  training.step(8)
  for _ in 0...ACCUM_STEPS
    other.next_batch
  end
  assert_eq(training.loader.seed, other.seed)
end

test("a file of something else is refused") do
  training = some_training()
  path = some_path("refused")
  training.save(path)
  bytes = File.read(path).bytes
  assert_raises("comes from another text") do
    load_bpe_training(path, TEXT + TEXT.upcase)
  end
  File.write(path, bytes.slice(0, bytes.length - 4))
  assert_raises("and this training takes") do
    load_bpe_training(path, TEXT + TEXT)
  end
  File.write(path, bytes.slice(8, bytes.length))
  assert_raises("is not a training") do
    load_bpe_training(path, TEXT + TEXT)
  end
  File.write(path, "short")
  assert_raises("is not a training") do
    load_bpe_training(path, TEXT + TEXT)
  end
  File.delete(path)
end

test("loss_on counts each token once, up to the last") do
  model = new_bpe_lm(256)
  let ids: Int[] = []
  for i in 0...SEQ * 2 + 5
    ids.push(i * 7 % 256)
  end
  # The pieces of SEQ, and what is left, by hand.
  sum = model.loss_on(ids.slice(0, SEQ + 1)) * SEQ.to_f
  sum += model.loss_on(ids.slice(SEQ, SEQ * 2 + 1)) * SEQ.to_f
  sum += model.loss_on(ids.slice(SEQ * 2, SEQ * 2 + 5)) * 4.0
  assert((model.loss_on(ids) - sum / (SEQ * 2 + 4).to_f).abs < 0.000001)

  # A model that gives the same chance to all has the loss of a table that has seen nothing.
  for i in 0...model.head.length
    model.head[i] = 0
  end
  assert((model.loss_on(ids) - Math.log(256.0)).abs < 0.0001)
  assert((frequency_loss([], ids, 256) - Math.log(256.0)).abs < 0.0001)
end

test("frequency_loss, by hand") do
  # Counts from 1: 3, 2 and 1 of 6. The first of `ids` has nothing before it.
  expected = (Math.log(6.0 / 2.0) + Math.log(6.0 / 1.0)) / 2.0
  assert((frequency_loss([0, 0, 1], [0, 1, 2], 3) - expected).abs < 0.000001)
end

test("the best weights come back") do
  training = some_training()
  val = training.tok.encode("types say what a step takes, and arenas build the code.")
  first = training.check(val)
  for _ in 0...6
    training.step(6)
  end
  second = training.check(val)
  assert(second < first)
  assert_eq(training.best_loss, second)

  # Worse weights change neither.
  for i in 0...training.model.head.length
    training.model.head[i] *= -5
  end
  assert(training.check(val) > second)
  assert_eq(training.best_loss, second)
  training.use_best
  assert_eq(training.model.loss_on(val), second)
end
