# A small causal Transformer that reads a text one byte at a time and says which one
# comes next. `backward` finds the gradients: compare with `examples/writer/error.zs`,
# where they are written by hand.
import "data.zs"
import "tensor.zs"

const VOCAB = 256
const DIM = 32
const HEADS = 4
const FFN = 64
const SEQ = 16

struct Transformer
  bytes: Float32[]
  places: Float32[]
  wq: Float32[]
  wk: Float32[]
  wv: Float32[]
  wo: Float32[]
  w1: Float32[]
  w2: Float32[]
  head: Float32[]

  # In the order in which `on` gives them to a tape.
  def weights -> Float32[][]
    [@bytes, @places, @wq, @wk, @wv, @wo, @w1, @w2, @head]
  end

  def on(tape: Tape) -> Int[]
    [
      tape.param(VOCAB, DIM, @bytes),
      tape.param(SEQ, DIM, @places),
      tape.param(DIM, DIM, @wq),
      tape.param(DIM, DIM, @wk),
      tape.param(DIM, DIM, @wv),
      tape.param(DIM, DIM, @wo),
      tape.param(DIM, FFN, @w1),
      tape.param(FFN, DIM, @w2),
      tape.param(DIM, VOCAB, @head)
    ]
  end

  # The mean loss of the texts of a batch.
  def loss(tape: Tape, batch: TextBatch) -> Int
    w = @on(tape)
    size = batch.seq_len
    total = -1
    for i in 0...batch.batch_size
      scores = _scores(tape, w, batch.inputs.slice(i * size, (i + 1) * size))
      one = tape.cross_entropy_rows(scores, batch.targets.slice(i * size, (i + 1) * size))
      total = if i == 0
        one
      else
        tape.add(total, one)
      end
    end
    tape.scale(total, 1.0 / batch.batch_size.to_f)
  end

  # Writes on after `start`, with the likeliest byte each time.
  def write(start: String, count: Int) -> String
    text = start.bytes
    for _ in 0...count
      arena
        tape = new_tape()
        let ids: Int[] = []
        for i in [text.length - SEQ, 0].max...text.length
          ids.push(text[i].to_i)
        end
        scores = tape.nodes[_scores(tape, @on(tape), ids)].data
        at = (ids.length - 1) * VOCAB
        best = 0
        for c in 1...VOCAB
          best = c if scores[at + c] > scores[at + best]
        end
        text.push(best.to_byte)
      end
    end
    text.to_s
  end
end

# For each byte of a text, how likely each byte is to come next: [length, VOCAB].
def _scores(tape: Tape, w: Int[], ids: Int[]) -> Int
  let places: Int[] = []
  for i in 0...ids.length
    places.push(i)
  end
  x = tape.add(tape.embedding(w[0], ids), tape.embedding(w[1], places))
  # What each byte takes from those before it.
  n = tape.rmsnorm(x, 0.00001)
  seen = tape.multihead_causal_attention(tape.matmul(n, w[2]), tape.matmul(n, w[3]), tape.matmul(n, w[4]), HEADS)
  x = tape.add(x, tape.matmul(seen, w[5]))
  # What it makes of that by itself.
  n = tape.rmsnorm(x, 0.00001)
  x = tape.add(x, tape.matmul(tape.silu(tape.matmul(n, w[6])), w[7]))
  tape.matmul(tape.rmsnorm(x, 0.00001), w[8])
end

def new_transformer(seed: Int) -> Transformer
  Transformer.new(
    bytes: rand_weights(VOCAB, DIM, seed),
    places: rand_weights(SEQ, DIM, seed + 1),
    wq: rand_weights(DIM, DIM, seed + 2),
    wk: rand_weights(DIM, DIM, seed + 3),
    wv: rand_weights(DIM, DIM, seed + 4),
    wo: rand_weights(DIM, DIM, seed + 5),
    w1: rand_weights(DIM, FFN, seed + 6),
    w2: rand_weights(FFN, DIM, seed + 7),
    head: rand_weights(DIM, VOCAB, seed + 8)
  )
end
