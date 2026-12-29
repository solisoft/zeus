def f(x: Float) -> Float
  4.0 / (1.0 + x * x)
end

n = 1000000
sum = 0.0
best = 0.0
odd = 0
parallel for i in 0...n
  y = f((i + 0.5) / n)
  sum += y
  best = [best, y].max
  odd += 1 if (y * 1000.0).to_i % 2 == 1
end
print((sum / n).round(9), best.round(3), odd)
