# Asks a model of the Qwen3 family, and writes its answer.
#
#     zeus run write.zs --native MODEL.gguf "What is the capital of France?" 200 0.7
import "gguf.zs"
import "model.zs"
import "talk.zs"
import "words.zs"

opened = clock()
file = open_gguf(System.argv[0])
words = words_of(file)
model = model_of(file, 1024)
most = System.argv.length > 2
count = 200
count = int(System.argv[2]) if most
let heat: Float32 = 0
heat = float(System.argv[3]).to_f32 if System.argv.length > 3
let ids: Int[] = []
ask(ids, words, System.argv[1])
start = clock()
print("open: #{(start - opened).round(2)} s")
last = model.read(ids)
read = clock()
written = 0
for _ in 0...count
  next_one = drawn(model.scores(last), heat)
  break if ends?(words, next_one)

  File.append("/dev/stdout", words.pieces[next_one])
  written += 1
  last = model.read([next_one])
end
print("")
print("read #{ids.length} pieces, #{(ids.length / (read - start)).round} a second; wrote #{written}, #{(written / (clock() - read)).round} a second")
