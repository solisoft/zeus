def longest(line: String) -> String
  best = ""
  for word in line.split(" ")
    best = word if word.length > best.length
  end
  best
end

let found: String[] = []
for line in ["a sky full of thunder", "bolt after bolt"]
  arena
    found.push_copy(longest(line))
  end
end
print(found.join(", "))
