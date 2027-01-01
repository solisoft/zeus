let counts: Hash<String, Int> = {}
for word in "rain sun rain".split(" ")
  counts[word] = counts.get(word, 0) + 1
end
print(counts["rain"])
