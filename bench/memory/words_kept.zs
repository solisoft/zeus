# `words.zs` without its `arena`: nothing is freed before the end.
total = 0
for i in 0...3000000
  line = "id #{i} qty #{i % 97} ok"
  for word in line.split(" ")
    total += word.to_i
  end
end
print(total)
