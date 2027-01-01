# Reads texts with a language model, and says how long each one took. It is the
# side of Zeus in `ollama.py`, which gives it one line for each thing to do:
#
#     length TEXT                how many pieces a text has
#     cut TEXT FROM COUNT PATH   writes some pieces of a text to a file
#     read PATH                  how many pieces, the seconds, and the next piece
#     write PATH COUNT           the same, then the seconds for `COUNT` more pieces
import "../examples/qwen/gguf.zs"
import "../examples/qwen/model.zs"
import "../examples/qwen/talk.zs"
import "../examples/qwen/words.zs"

file = open_gguf(System.argv[0])
words = words_of(file)
model = model_of(file, 4096)
model.start
print("ready")
while true
  line = input() ?? ""
  break if line == ""

  asked = line.split(" ")
  ids = words.of(File.read(asked[1]))
  if asked[0] == "length"
    print(ids.length)
    next
  elsif asked[0] == "cut"
    from = int(asked[2])
    some = ids.slice(from, from + int(asked[3]))
    File.write(asked[4], some.map { |id| words.pieces[id] }.join(""))
    print("done")
    next
  end

  model.seen = 0
  start = clock()
  last = model.read(ids)
  next_one = drawn(model.scores(last), 0)
  print("#{ids.length} #{clock() - start} #{next_one}")
  next if asked[0] == "read"

  start = clock()
  for _ in 0...int(asked[2])
    last = model.read([next_one])
    next_one = drawn(model.scores(last), 0)
  end
  print(clock() - start)
end
