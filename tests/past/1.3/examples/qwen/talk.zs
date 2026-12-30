# What a conversation looks like to a model, and which piece of its answer comes
# next.
import "words.zs"

# One of the pieces, each as likely as its score says. With a heat of 0, it is
# always the best one.
def drawn(scores: Float32[], heat: Float32) -> Int
  best = _best(scores)
  return best if heat == 0

  # Those that have a chance of more than 5 % of the best one.
  least = scores[best] + heat * Math.log(0.05)
  let chances: Float32[] = []
  let ids: Int[] = []
  all = 0.0
  for i in 0...scores.length
    next if scores[i] < least

    by = Math.exp((scores[i] - scores[best]) / heat)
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

# Where the highest score is. There are 150,000 of them for each piece, and the
# card waits meanwhile: this takes them by 8.
def _best(scores: Float32[]) -> Int
  whole = scores.length / 8 * 8
  tops = Float32x8.new(scores[0])
  for i in 0...whole / 8
    tops = [tops, scores.load(i * 8)].max
  end
  best = tops.max
  for i in whole...scores.length
    best = [best, scores[i]].max
  end
  for i in 0...scores.length
    return i if scores[i] == best
  end
  0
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
