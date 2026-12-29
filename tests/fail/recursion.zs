# fails: too many nested calls: this function calls itself too deeply, or without end at 3:1

def forever(n: Int) -> Int
  1 + again(n) * 2
end

def again(n: Int) -> Int
  forever(n + 1) + 1
end

print(forever(1))
