# What a conversation looks like to a model, and which piece of its answer comes
# next.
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

# Adds what the user said, and the start of the answer.
def ask(ids: Int[], words: Words, question: String)
  ids.push(words.piece("<|im_start|>"))
  _add(ids, words.of("user\n" + question))
  ids.push(words.piece("<|im_end|>"))
  _add(ids, words.of("\n"))
  ids.push(words.piece("<|im_start|>"))
  _add(ids, words.of("assistant\n"))
  # It has thought already: the answer comes at once.
  blank = words.of("\n\n")
  ids.push(words.piece("<think>"))
  _add(ids, blank)
  ids.push(words.piece("</think>"))
  _add(ids, blank)
end

# Adds what the model has answered to that.
def answer(ids: Int[], words: Words, text: String)
  _add(ids, words.of(text))
  ids.push(words.piece("<|im_end|>"))
  _add(ids, words.of("\n"))
end

# Does the answer end with this piece?
def ends?(words: Words, piece: Int) -> Bool
  piece == words.piece("<|im_end|>") or piece == words.piece("<|endoftext|>")
end

def _add(ids: Int[], more: Int[])
  for id in more
    ids.push(id)
  end
end
