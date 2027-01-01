# A Transformer that reads the tokens of `bpe.zs`, and its training, which can stop and
# go on later. `train_bpe_lm.zs` is the program.
#   - 2 layers, with rotary positions for each head, weighted RMSNorm, SwiGLU and dropout
#   - the gradients of several small batches for each step (`GradAccum`)
import "bpe.zs"
import "data.zs"
import "optim.zs"
import "tensor.zs"

const DIM = 32
const HEADS = 4
const FFN = 64
const SEQ = 16
const MICRO_BATCH = 2
const ACCUM_STEPS = 2

struct BpeBlock
  norm1: Float32[]
  wq: Float32[]
  wk: Float32[]
  wv: Float32[]
  wo: Float32[]
  norm2: Float32[]
  w_gate: Float32[]
  w_up: Float32[]
  w_down: Float32[]

  def weights -> Float32[][]
    [@norm1, @wq, @wk, @wv, @wo, @norm2, @w_gate, @w_up, @w_down]
  end

  def forward(tape: Tape, x: Int, w: Int[], at: Int, training: Bool, seed: Int) -> Int
    n1 = tape.rmsnorm_weighted(x, w[at], 0.00001)
    q = tape.matmul(n1, w[at + 1])
    k = tape.matmul(n1, w[at + 2])
    v = tape.matmul(n1, w[at + 3])
    attn = tape.matmul(tape.multihead_causal_attention_rope(q, k, v, HEADS), w[at + 4])
    x2 = tape.add(x, tape.dropout(attn, 0.05, seed, training))
    n2 = tape.rmsnorm_weighted(x2, w[at + 5], 0.00001)
    sw = tape.swiglu(n2, w[at + 6], w[at + 7])
    ff = tape.matmul(sw, w[at + 8])
    tape.add(x2, ff)
  end
end

def new_bpe_block(seed: Int) -> BpeBlock
  BpeBlock.new(
    norm1: Array.new(DIM, 1),
    wq: rand_weights(DIM, DIM, seed),
    wk: rand_weights(DIM, DIM, seed + 1),
    wv: rand_weights(DIM, DIM, seed + 2),
    wo: rand_weights(DIM, DIM, seed + 3),
    norm2: Array.new(DIM, 1),
    w_gate: rand_weights(DIM, FFN, seed + 4),
    w_up: rand_weights(DIM, FFN, seed + 5),
    w_down: rand_weights(FFN, DIM, seed + 6)
  )
end

struct BpeLm
  vocab: Int
  emb: Float32[]
  norm_f: Float32[]
  head: Float32[]
  b0: BpeBlock
  b1: BpeBlock

  def weights -> Float32[][]
    let out: Float32[][] = [@emb]
    for w in @b0.weights
      out.push(w)
    end
    for w in @b1.weights
      out.push(w)
    end
    out.push(@norm_f)
    out.push(@head)
    out
  end

  def on(tape: Tape) -> Int[]
    [
      tape.param(@vocab, DIM, @emb),
      tape.param(1, DIM, @b0.norm1),
      tape.param(DIM, DIM, @b0.wq),
      tape.param(DIM, DIM, @b0.wk),
      tape.param(DIM, DIM, @b0.wv),
      tape.param(DIM, DIM, @b0.wo),
      tape.param(1, DIM, @b0.norm2),
      tape.param(DIM, FFN, @b0.w_gate),
      tape.param(DIM, FFN, @b0.w_up),
      tape.param(FFN, DIM, @b0.w_down),
      tape.param(1, DIM, @b1.norm1),
      tape.param(DIM, DIM, @b1.wq),
      tape.param(DIM, DIM, @b1.wk),
      tape.param(DIM, DIM, @b1.wv),
      tape.param(DIM, DIM, @b1.wo),
      tape.param(1, DIM, @b1.norm2),
      tape.param(DIM, FFN, @b1.w_gate),
      tape.param(DIM, FFN, @b1.w_up),
      tape.param(FFN, DIM, @b1.w_down),
      tape.param(1, DIM, @norm_f),
      tape.param(DIM, @vocab, @head)
    ]
  end

  def _forward_nodes(tape: Tape, w: Int[], ids: Int[], training: Bool, seed: Int) -> Int
    x = tape.embedding(w[0], ids)
    x = @b0.forward(tape, x, w, 1, training, seed)
    x = @b1.forward(tape, x, w, 10, training, seed + 17)
    x = tape.rmsnorm_weighted(x, w[19], 0.00001)
    tape.matmul(x, w[20])
  end

  def batch_loss(tape: Tape, batch: TextBatch, training: Bool, seed: Int) -> Int
    w = @on(tape)
    size = batch.seq_len
    total = -1
    for i in 0...batch.batch_size
      inp = batch.inputs.slice(i * size, (i + 1) * size)
      tgt = batch.targets.slice(i * size, (i + 1) * size)
      logits = @_forward_nodes(tape, w, inp, training, seed + i * 31)
      one = tape.cross_entropy_rows(logits, tgt)
      total = if i == 0
        one
      else
        tape.add(total, one)
      end
    end
    tape.scale(total, 1.0 / batch.batch_size.to_f)
  end

  # The mean loss over all of `ids`, a piece of SEQ after the other.
  def loss_on(ids: Int[]) -> Float
    assert(ids.length > 1)
    total = 0.0
    from = 0
    while from + 1 < ids.length
      to = [from + SEQ, ids.length - 1].min
      arena
        tape = new_tape()
        logits = @_forward_nodes(tape, @on(tape), ids.slice(from, to), false, 0)
        loss = tape.cross_entropy_rows(logits, ids.slice(from + 1, to + 1))
        total += tape.item(loss) * (to - from).to_f
      end
      from = to
    end
    total / (ids.length - 1).to_f
  end

  def generate(tok: BpeTokenizer, prompt: String, count: Int, temp: Float, top_k: Int, top_p: Float, seed: Int) -> String
    ids = tok.encode(prompt)
    assert(ids.length > 0)
    rng = seed
    for _ in 0...count
      rng = (rng * 1_664_525 + 1_013_904_223) % 2_147_483_647
      arena
        tape = new_tape()
        w = @on(tape)
        start = [ids.length - SEQ, 0].max
        window = ids.slice(start, ids.length)
        logits = @_forward_nodes(tape, w, window, false, 0)
        next_id = sample_top_p(tape.nodes[logits].data, window.length - 1, @vocab, temp, top_k, top_p, rng)
        ids.push(next_id)
      end
    end
    tok.decode(ids)
  end
end

def new_bpe_lm(vocab: Int) -> BpeLm
  BpeLm.new(
    vocab: vocab,
    emb: rand_weights(vocab, DIM, 1),
    norm_f: Array.new(DIM, 1),
    head: rand_weights(DIM, vocab, 2),
    b0: new_bpe_block(10),
    b1: new_bpe_block(30)
  )
end

# The loss of a table that only knows how often each token comes in `train`: a model
# that has learned something does better.
def frequency_loss(train: Int[], ids: Int[], vocab: Int) -> Float
  let counts: Float[] = Array.new(vocab, 1.0)
  for id in train
    counts[id] += 1.0
  end
  total = (train.length + vocab).to_f
  loss = 0.0
  for at in 1...ids.length
    loss -= Math.log(counts[ids[at]] / total)
  end
  loss / (ids.length - 1).to_f
end

struct BpeTraining
  tok: BpeTokenizer
  model: BpeLm
  opt: AdamW
  accum: GradAccum
  loader: TokenLoader
  done: Int
  best_loss: Float
  best: Float32[][]

  # One step of `steps`, and the loss on its texts.
  def step(steps: Int) -> Float
    @opt.lr = cosine_lr(@done, steps, 0.015, 0.002, [steps / 10, 1].max)
    @accum.zero
    total = 0.0
    for micro in 0...ACCUM_STEPS
      arena
        tape = new_tape()
        loss = @model.batch_loss(tape, @loader.next_batch, true, @done * 100 + micro + 1)
        total += tape.item(loss)
        tape.backward(loss)
        @accum.accumulate(tape)
      end
    end
    arena
      tape = new_tape()
      @model.on(tape)
      @accum.apply_to(tape)
      clip_grad_norm(tape, 2.0)
      @opt.step(tape)
    end
    @done += 1
    total / ACCUM_STEPS.to_f
  end

  # The loss on a text that it does not train on. `best` keeps the weights that did best.
  def check(ids: Int[]) -> Float
    loss = @model.loss_on(ids)
    if loss < @best_loss
      @best_loss = loss
      _copy(@model.weights, @best)
    end
    loss
  end

  # Puts the best weights in the model, to write with them. The training cannot go on
  # from there: save it before.
  def use_best
    _copy(@best, @model.weights)
  end

  # All that it needs to go on, in one file. It has another name until all is there, so
  # a program that stops in the middle leaves the one before, and never a part of each.
  def save(path: String)
    part = "#{path}.part"
    tok = @tok.pack
    let head: Int[] = [MARK, tok.length, @done, @loader.seed, _mark_of(@loader.data)]
    let loss: Float[] = [@best_loss]
    File.write(part, head.to_bytes)
    File.append(part, loss.to_bytes)
    File.append(part, tok)
    for group in [@model.weights, @opt.m, @opt.v, @best]
      for one in group
        File.append(part, one.to_bytes)
      end
    end
    File.rename(part, path)
  end
end

# What a file of `save` begins with: "ZBPELM1" as a number, then the length of the
# tokenizer, the steps, the seed of the loader, a mark of the text, and the best loss.
const MARK = 0x5a4250454c4d31
const HEAD = 48

def _copy(from: Float32[][], to: Float32[][])
  for k in 0...from.length
    for i in 0...from[k].length
      to[k][i] = from[k][i]
    end
  end
end

# A number that says if a text is the same.
def _mark_of(ids: Int[]) -> Int
  mark = ids.length
  for id in ids
    mark = (mark * 1_664_525 + id + 1) % 2_147_483_647
  end
  mark
end

def _training(tok: BpeTokenizer, text: String) -> BpeTraining
  model = new_bpe_lm(tok.vocab_size)
  weights = model.weights
  let best: Float32[][] = []
  for w in weights
    best.push(w.slice(0, w.length))
  end
  BpeTraining.new(
    tok: tok,
    model: model,
    opt: adamw_for(weights, 0.015, 0.01),
    accum: grad_accum_for(weights),
    loader: new_token_loader(tok.encode(text), SEQ, MICRO_BATCH, 42),
    done: 0,
    best_loss: 1.0 / 0.0,
    best: best
  )
end

# A training from the start on `text`, with at most `vocab` tokens.
def new_bpe_training(text: String, vocab: Int) -> BpeTraining
  _training(train_bpe(text, vocab), text)
end

# Goes on from the file of `save`, with the same text.
def load_bpe_training(path: String, text: String) -> BpeTraining
  bytes = File.read(path).bytes
  throw "#{path} is not a training" if bytes.length < HEAD

  head = Int.from_bytes(bytes.slice(0, HEAD - 8))
  throw "#{path} is not a training" if head[0] != MARK or head[1] < 0 or head[1] > bytes.length - HEAD or head[2] < 0

  at = HEAD + head[1]
  training = _training(unpack_bpe(bytes.slice(HEAD, at)), text)
  groups = [training.model.weights, training.opt.m, training.opt.v, training.best]
  size = at
  for group in groups
    for one in group
      size += one.length * 4
    end
  end
  throw "#{path} has #{bytes.length} bytes, and this training takes #{size}" if bytes.length != size
  throw "#{path} comes from another text" if head[4] != _mark_of(training.loader.data)

  for group in groups
    for one in group
      read = Float32.from_bytes(bytes.slice(at, at + one.length * 4))
      for i in 0...one.length
        one[i] = read[i]
      end
      at += one.length * 4
    end
  end
  training.done = head[2]
  training.opt.done = head[2]
  training.loader.seed = head[3]
  training.best_loss = Float.from_bytes(bytes.slice(HEAD - 8, HEAD))[0]
  training
end
