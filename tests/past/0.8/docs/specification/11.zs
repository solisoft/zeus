def say(n: Int) -> Int
  print("say", n)
  n
end

xs = [0, 0]
xs[say(1)] += say(2) * say(3)
print(xs, not say(4) == 5, false and say(6) == 6)
