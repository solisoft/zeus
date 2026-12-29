def smallest(from: Int, to: Int, ok: Fn(Int) -> Bool) -> Int
  for i in from..to
    return i if ok(i)
  end
  -1
end

def pairs(n: Int, visit: Fn(Int, Int) -> Void)
  for i in 0...n
    for j in i + 1...n
      visit(i, j)
    end
  end
end

print(smallest(1, 100) { |n| n * n > 50 })
seen = 0
pairs(4) do |i, j|
  seen += i * j
end
print(seen)
