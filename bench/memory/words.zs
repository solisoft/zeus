# The same work as `bench/words.zs`, written as one writes it in Zeus.
total = 0
for i in 0...3000000
  arena
    line = "id #{i} qty #{i % 97} ok"
    for word in line.split(" ")
      total += word.to_i
    end
  end
end
print(total)
