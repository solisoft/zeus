words = ["a", "bc", "def"]
sizes = Array.new(words.length, 0)
parallel for i in 0...words.length
  sizes[i] = words[i].length
end
print(sizes)
