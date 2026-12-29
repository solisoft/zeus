def squares(n: Int) -> Int[]
  let out: Int[] = []
  for i in 0...n
    out.push(i * i)
  end
  out
end

total = 0
for round in 1..1000
  arena
    xs = squares(100)
    total += xs[-1]
  end
end
print(total)
