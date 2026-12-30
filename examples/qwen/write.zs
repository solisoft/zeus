# Asks a model of the Qwen3 family, and writes its answer.
#
#     zeus run write.zs --native MODEL.gguf "What is the capital of France?" 200 0.7
import "gguf.zs"
import "model.zs"
import "words.zs"

# One of the pieces, each as likely as its score says. With a heat of 0, it is
# always the best one.
def drawn(scores: Float32[], heat: Float32) -> Int
  best = 0
  for i in 1...scores.length
    best = i if scores[i] > scores[best]
  end
  return best if heat == 0

  # Those that have a chance of more than 5 % of the best one.
  let chances: Float32[] = []
  let ids: Int[] = []
  all = 0.0
  for i in 0...scores.length
    by = Math.exp((scores[i] - scores[best]) / heat)
    next if by < 0.05

    chances.push(by)
    ids.push(i)
    all += by.to_f
  end
  left = Math.random * all
  for i in 0...ids.length
    left -= chances[i].to_f
    return ids[i] if left < 0
  end
  best
end

# What a question looks like to the model, which then writes an answer.
def asked(words: Words, question: String) -> Int[]
  open = words.piece("<|im_start|>")
  close = words.piece("<|im_end|>")
  line = words.of("\n")
  blank = words.of("\n\n")
  [
    [open],
    words.of("user\n" + question),
    [close],
    line,
    [open],
    words.of("assistant\n"),
    # It has thought already: the answer comes at once.
    [words.piece("<think>")],
    blank,
    [words.piece("</think>")],
    blank
  ].reduce(fn(all, some) joined(all, some), [open].take(0))
end

def joined(a: Int[], b: Int[]) -> Int[]
  out = a.slice(0)
  for x in b
    out.push(x)
  end
  out
end

opened = clock()
file = open_gguf(System.argv[0])
words = words_of(file)
model = model_of(file, 1024)
most = System.argv.length > 2
count = 200
count = int(System.argv[2]) if most
let heat: Float32 = 0
heat = float(System.argv[3]).to_f32 if System.argv.length > 3
ids = asked(words, System.argv[1])
start = clock()
print("open: #{(start - opened).round(2)} s")
last = model.read(ids)
read = clock()
ends = [words.piece("<|im_end|>"), words.piece("<|endoftext|>")]
written = 0
for _ in 0...count
  next_one = drawn(model.scores(last), heat)
  break if ends.includes?(next_one)

  File.append("/dev/stdout", words.pieces[next_one])
  written += 1
  last = model.read([next_one])
end
print("")
print("read #{ids.length} pieces, #{(ids.length / (read - start)).round} a second; wrote #{written}, #{(written / (clock() - read)).round} a second")
