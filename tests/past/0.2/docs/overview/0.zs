def split(text: String) -> String[]
  let words: String[] = []
  start = 0
  for i in 0..text.bytesize
    if i == text.bytesize or text.byte(i) == 32
      words.push(text.byteslice(start, i - start))
      start = i + 1
    end
  end
  words
end

let longest: String[] = []
for line in ["a sky full of thunder", "bolt after bolt"]
  arena
    best = ""
    for word in split(line)
      best = word if word.length > best.length
    end
    longest.push_copy(best)
  end
end
print(longest[0], longest[1])
