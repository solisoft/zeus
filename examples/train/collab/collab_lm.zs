# Collaborative Local SGD demo on a 4-head causal Transformer LM (16,896 params):
#   1. Int8 symmetric delta compression (~4x smaller messages per round)
#   2. Coordinator-side validation & L2 norm clipping (`decode_delta_checked`)
#   3. A validation-loss gate, on a text that is not trained on
#   4. Scores at the end on a third text, beside those of one machine alone
#   5. Coordinate-wise trimmed mean across accepted contributors
#
#   zeus run examples/train/collab/collab_lm.zs
import "../data.zs"
import "../optim.zs"
import "../tensor.zs"
import "collab.zs"

const VOCAB = 128
const DIM = 32
const HEADS = 4
const FFN = 64
const SEQ = 16
const PARAMS = VOCAB * DIM + SEQ * DIM + 4 * DIM * DIM + DIM * FFN + FFN * DIM + DIM * VOCAB

def split_weights(flat: Float32[]) -> Float32[][]
  at = 0
  let sizes: Int[] = [VOCAB * DIM, SEQ * DIM, DIM * DIM, DIM * DIM, DIM * DIM, DIM * DIM, DIM * FFN, FFN * DIM, DIM * VOCAB]
  let ws: Float32[][] = []
  for sz in sizes
    ws.push(flat.slice(at, at + sz))
    at += sz
  end
  ws
end

def join_weights(ws: Float32[][]) -> Float32[]
  let out: Float32[] = Array.new(PARAMS, 0)
  at = 0
  for w in ws
    for i in 0...w.length
      out[at + i] = w[i]
    end
    at += w.length
  end
  out
end

struct Lm
  tok_emb: Float32[]
  pos_emb: Float32[]
  wq: Float32[]
  wk: Float32[]
  wv: Float32[]
  wo: Float32[]
  w1: Float32[]
  w2: Float32[]
  lm_head: Float32[]

  def weights -> Float32[][]
    [@tok_emb, @pos_emb, @wq, @wk, @wv, @wo, @w1, @w2, @lm_head]
  end

  def forward(tape: Tape, ids: Int[]) -> Int
    tok = tape.param(VOCAB, DIM, @tok_emb)
    pos = tape.param(SEQ, DIM, @pos_emb)
    wq = tape.param(DIM, DIM, @wq)
    wk = tape.param(DIM, DIM, @wk)
    wv = tape.param(DIM, DIM, @wv)
    wo = tape.param(DIM, DIM, @wo)
    w1 = tape.param(DIM, FFN, @w1)
    w2 = tape.param(FFN, DIM, @w2)
    head = tape.param(DIM, VOCAB, @lm_head)
    let pos_ids: Int[] = []
    for i in 0...ids.length
      pos_ids.push(i)
    end
    x = tape.add(tape.embedding(tok, ids), tape.embedding(pos, pos_ids))
    n1 = tape.rmsnorm(x, 0.00001)
    attn = tape.matmul(tape.multihead_causal_attention(tape.matmul(n1, wq), tape.matmul(n1, wk), tape.matmul(n1, wv), HEADS), wo)
    x2 = tape.add(x, attn)
    n2 = tape.rmsnorm(x2, 0.00001)
    ff = tape.matmul(tape.silu(tape.matmul(n2, w1)), w2)
    tape.matmul(tape.rmsnorm(tape.add(x2, ff), 0.00001), head)
  end
end

def lm_from_flat(flat: Float32[]) -> Lm
  ws = split_weights(flat)
  Lm.new(
    tok_emb: ws[0],
    pos_emb: ws[1],
    wq: ws[2],
    wk: ws[3],
    wv: ws[4],
    wo: ws[5],
    w1: ws[6],
    w2: ws[7],
    lm_head: ws[8]
  )
end

# Pieces of a text of SEQ bytes, one after the other, and the byte after each.
struct Windows
  inputs: Int[][]
  targets: Int[][]
end

def windows(text: String) -> Windows
  bytes = text.bytes
  let inputs: Int[][] = []
  let targets: Int[][] = []
  for w in 0...(bytes.length - 1) / SEQ
    let inp: Int[] = []
    let tgt: Int[] = []
    for i in w * SEQ...(w + 1) * SEQ
      inp.push(bytes[i].to_i)
      tgt.push(bytes[i + 1].to_i)
    end
    inputs.push(inp)
    targets.push(tgt)
  end
  assert(inputs.length > 0)
  Windows.new(inputs: inputs, targets: targets)
end

def eval_lm(flat: Float32[], text: Windows) -> Float
  total = 0.0
  for w in 0...text.inputs.length
    arena
      lm = lm_from_flat(flat)
      tape = new_tape()
      logits = lm.forward(tape, text.inputs[w])
      total += tape.item(tape.cross_entropy_rows(logits, text.targets[w]))
    end
  end
  total / text.inputs.length.to_f
end

def local_train_lm(base: Float32[], corpus: String, seed: Int, steps: Int, lr: Float) -> Float32[]
  lm = lm_from_flat(base)
  opt = adamw_for(lm.weights, lr, 0.01)
  loader = new_text_loader(corpus, SEQ, 1, seed)
  for _ in 0...steps
    arena
      batch = loader.next_batch
      tape = new_tape()
      logits = lm.forward(tape, batch.inputs)
      loss = tape.cross_entropy_rows(logits, batch.targets)
      tape.backward(loss)
      clip_grad_norm(tape, 2.0)
      opt.step(tape)
    end
  end
  join_weights(lm.weights)
end

def apply_flat_delta(base: Float32[], delta: Float32[]) -> Float32[]
  let out: Float32[] = Array.new(base.length, 0)
  for i in 0...base.length
    out[i] = base[i] + delta[i]
  end
  out
end

# The loss of a table that only knows how often each byte comes.
def unigram_loss(train_text: String, text: Windows) -> Float
  let counts: Float[] = Array.new(VOCAB, 1.0)
  for b in train_text.bytes
    counts[b.to_i] += 1.0
  end
  total = counts.sum
  loss = 0.0
  for tgt in text.targets
    for t in tgt
      loss -= Math.log(counts[t] / total)
    end
  end
  loss / (text.targets.length * SEQ).to_f
end

def init_lm -> Float32[]
  let ws: Float32[][] = [
    rand_weights(VOCAB, DIM, 1),
    rand_weights(SEQ, DIM, 2),
    rand_weights(DIM, DIM, 3),
    rand_weights(DIM, DIM, 4),
    rand_weights(DIM, DIM, 5),
    rand_weights(DIM, DIM, 6),
    rand_weights(DIM, FFN, 7),
    rand_weights(FFN, DIM, 8),
    rand_weights(DIM, VOCAB, 9)
  ]
  join_weights(ws)
end

# The coordinator chooses with `gate`. The scores at the end are on `test`, which
# neither the training nor the choice has seen.
train_corpus = "zeus builds fast native code with arenas and types. solis keeps the web and routes. "
gate = windows("zeus keeps fast code with types.")
test_set = windows("solis builds native routes and the web with fast arenas.")

uni = unigram_loss(train_corpus, test_set)
init_w = init_lm()
start_loss = eval_lm(init_w, test_set)
single_loss = 0.0
for seed in [7, 8, 9]
  single_loss += eval_lm(local_train_lm(init_w, train_corpus, seed, 60, 0.01), test_set) / 3.0
end

weights = init_w.slice(0, init_w.length)
rounds = 15
local_steps = 4
honest_ok = 0
honest_no = 0
poison_ok = 0
poison_no = 0

for r in 0...rounds
  base_loss = eval_lm(weights, gate)
  let deltas: Float32[][] = []
  # 4 honest contributors.
  for w in 0...4
    updated = local_train_lm(weights, train_corpus, 100 + w * 31 + r * 997, local_steps, 0.01)
    msg = encode_delta(weights, updated)
    dec = decode_delta_checked(msg, PARAMS, 15.0)
    if dec != nil and accepts_delta(base_loss, eval_lm(apply_flat_delta(weights, dec), gate), 0.5)
      deltas.push(dec)
      honest_ok += 1
    else
      honest_no += 1
    end
  end
  # 1 malicious contributor crafting its own unclipped alternating Q8Delta.
  let poison_q: Int8[] = Array.new(PARAMS, 0)
  for i in 0...PARAMS
    poison_q[i] = if i % 2 == 0
      127.to_i8
    else
      (-127).to_i8
    end
  end
  evil_msg = Q8Delta.new(scale: (20.0 / 127.0).to_f32, values: poison_q)
  p_dec = decode_delta_checked(evil_msg, PARAMS, 15.0)
  if p_dec != nil and accepts_delta(base_loss, eval_lm(apply_flat_delta(weights, p_dec), gate), 0.5)
    deltas.push(p_dec)
    poison_ok += 1
  else
    poison_no += 1
  end
  if deltas.length >= 3
    trim = if deltas.length >= 5
      1
    else
      0
    end
    agg = trimmed_mean_deltas(deltas, trim)
    weights = apply_flat_delta(weights, agg)
  end
end

end_loss = eval_lm(weights, test_set)
fp32_kb = (PARAMS * 4).to_f / 1024.0
q8_kb = (PARAMS + 4).to_f / 1024.0
print("Collaborative Local SGD 4-head Transformer (#{PARAMS} params, #{rounds} rounds x #{local_steps} local steps):")
print("  delta size:        #{fp32_kb.round(1)} KB (fp32) -> #{q8_kb.round(1)} KB (q8, #{(fp32_kb / q8_kb).round(2)}x smaller)")
print("  Loss on a text that nobody has seen:")
print("    before:          #{start_loss.round(2)}")
print("    table of bytes:  #{uni.round(2)}")
print("    one machine:     #{single_loss.round(2)} (60 steps in a row, mean of 3 starts)")
print("    together:        #{end_loss.round(2)}")
print("  honest gate:       #{honest_ok} accepted, #{honest_no} rejected")
print("  poison gate:       #{poison_ok} accepted, #{poison_no} rejected")
