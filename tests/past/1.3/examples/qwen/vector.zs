# What a text means, as numbers: two texts that speak of the same thing have
# vectors that go the same way.
#
#     zeus run vector.zs --native MODEL.gguf "a text" "another"
import "gguf.zs"
import "model.zs"
import "words.zs"

file = open_gguf(System.argv[0])
words = words_of(file)
model = model_of(file, 512)
texts = System.argv.drop(1)
last = words.piece("<|endoftext|>")
let vectors: Float32[][] = []
for text in texts
  ids = words.of(text)
  ids.push(last)
  vectors.push(model.vector(ids))
end
for i in 0...texts.length
  print(vectors[i].take(6), texts[i])
  for j in 0...i
    print("  as #{j + 1}:", vectors[i].dot(vectors[j]).round(4))
  end
end
