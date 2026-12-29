def collatz(n: Int) -> Int
  steps = 0
  while n > 1
    if n % 2 == 0
      n /= 2
    else
      n = 3 * n + 1
    end
    steps += 1
  end
  steps
end

steps = Array.new(100000, 0)
parallel for i in 0...steps.length
  steps[i] = collatz(i + 1)
end
print(steps.sum, steps[26])
