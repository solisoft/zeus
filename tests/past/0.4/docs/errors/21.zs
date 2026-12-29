def part(xs: Int[], from: Int, to: Int) -> Int
  total = 0
  for i in from...to
    total += xs[i]
  end
  total
end

xs = Array.new(1000, 3)
parts = Array.new(10, 0)
parallel for p in 0...parts.length
  parts[p] = part(xs, p * 100, p * 100 + 100)
end
print(parts.sum)
