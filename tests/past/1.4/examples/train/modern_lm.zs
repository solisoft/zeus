# Multi-layer modern causal Transformer (per-head RoPE + RMSNorm(gamma) + SwiGLU
# + temperature/top-k sampling) followed by a LoRA fine-tuning demo on top of
# frozen base weights.
#
#   zeus run examples/train/modern_lm.zs
import "data.zs"
import "optim.zs"
import "tensor.zs"

const VOCAB = 128
const DIM = 32
const HEADS = 4
const FFN = 64
const SEQ = 16
const LORA_RANK = 4

struct Block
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

  def _w(tape: Tape, rows: Int, cols: Int, data: Float32[], frozen: Bool) -> Int
    if frozen
      tape.value(rows, cols, data)
    else
      tape.param(rows, cols, data)
    end
  end

  def forward(tape: Tape, x: Int, training: Bool, seed: Int, frozen: Bool) -> Int
    n1 = tape.rmsnorm_weighted(x, @_w(tape, 1, DIM, @norm1, frozen), 0.00001)
    q = tape.matmul(n1, @_w(tape, DIM, DIM, @wq, frozen))
    k = tape.matmul(n1, @_w(tape, DIM, DIM, @wk, frozen))
    v = tape.matmul(n1, @_w(tape, DIM, DIM, @wv, frozen))
    attn = tape.matmul(tape.multihead_causal_attention_rope(q, k, v, HEADS), @_w(tape, DIM, DIM, @wo, frozen))
    x2 = tape.add(x, tape.dropout(attn, 0.05, seed, training))
    n2 = tape.rmsnorm_weighted(x2, @_w(tape, 1, DIM, @norm2, frozen), 0.00001)
    sw = tape.swiglu(n2, @_w(tape, DIM, FFN, @w_gate, frozen), @_w(tape, DIM, FFN, @w_up, frozen))
    ff = tape.matmul(sw, @_w(tape, FFN, DIM, @w_down, frozen))
    tape.add(x2, ff)
  end
end

def new_block(seed: Int) -> Block
  Block.new(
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

struct ModernLm
  emb: Float32[]
  norm_f: Float32[]
  head: Float32[]
  b0: Block
  b1: Block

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

  def _body(tape: Tape, ids: Int[], training: Bool, seed: Int, frozen: Bool) -> Int
    emb_node = if frozen
      tape.value(VOCAB, DIM, @emb)
    else
      tape.param(VOCAB, DIM, @emb)
    end
    x = tape.embedding(emb_node, ids)
    x = @b0.forward(tape, x, training, seed, frozen)
    x = @b1.forward(tape, x, training, seed + 17, frozen)
    norm_node = if frozen
      tape.value(1, DIM, @norm_f)
    else
      tape.param(1, DIM, @norm_f)
    end
    tape.rmsnorm_weighted(x, norm_node, 0.00001)
  end

  def forward(tape: Tape, ids: Int[], training: Bool, seed: Int) -> Int
    tape.matmul(@_body(tape, ids, training, seed, false), tape.param(DIM, VOCAB, @head))
  end

  def sample(prompt: String, count: Int, temp: Float, top_k: Int, seed: Int) -> String
    text = prompt.bytes
    rng = seed
    for _ in 0...count
      rng = (rng * 1_664_525 + 1_013_904_223) % 2_147_483_647
      arena
        tape = new_tape()
        let ids: Int[] = []
        for i in [text.length - SEQ, 0].max...text.length
          ids.push(text[i].to_i)
        end
        logits = @forward(tape, ids, false, 0)
        tok = sample_logits(tape.nodes[logits].data, ids.length - 1, VOCAB, temp, top_k, rng)
        text.push(tok.to_byte)
      end
    end
    text.to_s
  end
end

def new_modern_lm -> ModernLm
  ModernLm.new(
    emb: rand_weights(VOCAB, DIM, 1),
    norm_f: Array.new(DIM, 1),
    head: rand_weights(DIM, VOCAB, 2),
    b0: new_block(10),
    b1: new_block(30)
  )
end

corpus = "zeus builds fast native code with arenas, types, and vulkan gpu loops. "
loader = new_text_loader(corpus, SEQ, 2, 42)
model = new_modern_lm()
opt = adamw_for(model.weights, 0.015, 0.01)

steps = 280
for step in 0...steps
  opt.lr = cosine_lr(step, steps, 0.015, 0.002, 20)
  arena
    batch = loader.next_batch
    tape = new_tape()
    logits = model.forward(tape, batch.inputs, true, step + 1)
    loss = tape.cross_entropy_rows(logits, batch.targets)
    tape.backward(loss)
    clip_grad_norm(tape, 2.0)
    opt.step(tape)
    if step % 70 == 0 or step == steps - 1
      print("step #{step}: loss = #{tape.item(loss).round(4)}, lr = #{opt.lr.round(4)}")
    end
  end
end

print("greedy:  #{model.sample("zeus builds ", 24, 0.0, 1, 7)}")
print("sampled: #{model.sample("zeus builds ", 24, 0.9, 5, 7)}")

# LoRA fine-tuning demo: freeze the entire base model and train only low-rank A & B.
frozen_head = model.head.slice(0, model.head.length)
lora_a = rand_weights(DIM, LORA_RANK, 99)
lora_b = Array.new(LORA_RANK * VOCAB, 0.0).map { |x| x.to_f32 }
lora_opt = adamw_for([lora_a, lora_b], 0.02, 0.0)
target_corpus = "soli keeps the web and routes. "
ft_loader = new_text_loader(target_corpus, SEQ, 1, 77)
start_ft = 0.0
end_ft = 0.0
for step in 0...40
  arena
    batch = ft_loader.next_batch
    tape = new_tape()
    last_norm = model._body(tape, batch.inputs, false, 0, true)
    logits = tape.lora_linear(
      last_norm,
      tape.value(DIM, VOCAB, frozen_head),
      tape.param(DIM, LORA_RANK, lora_a),
      tape.param(LORA_RANK, VOCAB, lora_b),
      2.0
    )
    loss = tape.cross_entropy_rows(logits, batch.targets)
    lv = tape.item(loss)
    start_ft = lv if step == 0
    end_ft = lv if step == 39
    tape.backward(loss)
    lora_opt.step(tape)
  end
end
print("LoRA head (#{LORA_RANK * (DIM + VOCAB)} trainable vs #{DIM * VOCAB} frozen): loss #{start_ft.round(4)} -> #{end_ft.round(4)}")
