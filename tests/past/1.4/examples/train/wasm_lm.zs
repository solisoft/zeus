# Train and sample a 4-head causal Transformer LM (25,088 params) inside WebAssembly.
#
#   zeus build examples/train/wasm_lm.zs --wasm -o target/wasm_lm.js
#
# Only fixed-size flat weight & AdamW buffers live in `keep` memory; every
# training step and generation step frees its autograd `Tape` in an `arena`.
import "data.zs"
import "optim.zs"
import "tensor.zs"
import "transformer.zs"

const PARAMS = VOCAB * DIM + SEQ * DIM + 4 * DIM * DIM + DIM * FFN + FFN * DIM + DIM * VOCAB

keep flat_weights: Float32[] = Array.new(PARAMS, 0)
keep opt_m: Float32[] = Array.new(PARAMS, 0)
keep opt_v: Float32[] = Array.new(PARAMS, 0)
keep opt_step: Int[] = [0]

def _fill(dst: Float32[], off: Int, src: Float32[])
  for i in 0...src.length
    dst[off + i] = src[i]
  end
end

def _load_model(flat: Float32[]) -> Transformer
  at = 0
  b = flat.slice(at, at + VOCAB * DIM)
  at += VOCAB * DIM
  p = flat.slice(at, at + SEQ * DIM)
  at += SEQ * DIM
  wq = flat.slice(at, at + DIM * DIM)
  at += DIM * DIM
  wk = flat.slice(at, at + DIM * DIM)
  at += DIM * DIM
  wv = flat.slice(at, at + DIM * DIM)
  at += DIM * DIM
  wo = flat.slice(at, at + DIM * DIM)
  at += DIM * DIM
  w1 = flat.slice(at, at + DIM * FFN)
  at += DIM * FFN
  w2 = flat.slice(at, at + FFN * DIM)
  at += FFN * DIM
  head = flat.slice(at, at + DIM * VOCAB)
  Transformer.new(bytes: b, places: p, wq: wq, wk: wk, wv: wv, wo: wo, w1: w1, w2: w2, head: head)
end

def _store_model(model: Transformer, dst: Float32[])
  at = 0
  for w in model.weights
    _fill(dst, at, w)
    at += w.length
  end
end

def _store_opt(opt: AdamW, m_dst: Float32[], v_dst: Float32[], step_dst: Int[])
  at = 0
  for k in 0...opt.m.length
    _fill(m_dst, at, opt.m[k])
    _fill(v_dst, at, opt.v[k])
    at += opt.m[k].length
  end
  step_dst[0] = opt.done
end

def _load_opt(model: Transformer, lr: Float, wd: Float, m_src: Float32[], v_src: Float32[], step_src: Int[]) -> AdamW
  opt = adamw_for(model.weights, lr, wd)
  at = 0
  for k in 0...opt.m.length
    n = opt.m[k].length
    ms = m_src.slice(at, at + n)
    vs = v_src.slice(at, at + n)
    for i in 0...n
      opt.m[k][i] = ms[i]
      opt.v[k][i] = vs[i]
    end
    at += n
  end
  opt.done = step_src[0]
  opt
end

# Deterministically initialize weights and zero AdamW state. Returns parameter count.
export def init(seed: Int) -> Int
  model = new_transformer(seed)
  _store_model(model, flat_weights)
  for i in 0...PARAMS
    opt_m[i] = 0
    opt_v[i] = 0
  end
  opt_step[0] = 0
  PARAMS
end

# Run `steps` training steps on `corpus` inside WebAssembly. Returns final loss.
export def train_steps(corpus: String, steps: Int, lr: Float) -> Float
  assert(steps > 0 and corpus.bytesize > SEQ)
  model = _load_model(flat_weights)
  opt = _load_opt(model, lr, 0.01, opt_m, opt_v, opt_step)
  loader = new_text_loader(corpus, SEQ, 2, 42 + opt.done)
  last_loss = 0.0
  for _ in 0...steps
    arena
      batch = loader.next_batch
      tape = new_tape()
      loss = model.loss(tape, batch)
      last_loss = tape.item(loss)
      tape.backward(loss)
      clip_grad_norm(tape, 2.0)
      opt.step(tape)
    end
  end
  _store_model(model, flat_weights)
  _store_opt(opt, opt_m, opt_v, opt_step)
  last_loss
end

# Generate `count` bytes greedily starting from `prompt`.
export def generate(prompt: String, count: Int) -> String
  assert(prompt.bytesize > 0 and count >= 0)
  model = _load_model(flat_weights)
  model.write(prompt, count)
end
