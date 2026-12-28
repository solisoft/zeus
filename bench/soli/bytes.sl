# Words in 2.6 MB of text, byte by byte.
def count_words(text: String) -> Int
  n = 0
  inside = false
  for b in text.bytes
    space = b == 32 || b == 10
    n += 1 if !space && !inside
    inside = !space
  end
  n
end
text = "the bolt fell on the hill\n" * 100000
t = clock()
r = count_words(text)
print("words in text:", ((clock() - t) * 1000).round, "ms,", r)
