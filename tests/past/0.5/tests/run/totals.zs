# Totals of parallel loops. The answers do not depend on the number of cores.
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

struct Cell
  weight: Float32
end

def total_of(xs: Float[]) -> Float
  total = 0.0
  parallel for i in 0...xs.length
    total += xs[i]
  end
  total
end

xs = Array.new(5000, 0.0)
parallel for i in 0...xs.length
  xs[i] = i.to_f * 0.1
end
alone = 0.0
for x in xs
  alone += x
end
total = total_of(xs)
print(total, (alone - total).abs < 0.000001, total_of([]), total_of([0.1, 0.2, 0.3]) == 0.1 + 0.2 + 0.3)

count = 5
most = 0
least = 1000000
sign = 1
sum = 0
steps = Array.new(20001, 0)
parallel for i in 1..20000
  c = collatz(i)
  steps[i] = c
  count += 1 if c > 100
  most = [most, c].max
  least = [least, c, 7].min
  sign *= -1
  sum = sum + c
  for k in 0...3
    sum -= k
  end
  [1, 2].each { |k| sum += k }
end
print(count, most, least, sign, sum, steps.sum)

# In a loop inside another one, and in a block.
pairs = 0
parallel for i in 0...100
  parallel for j in 0...i
    pairs += 1 if (i + j) % 3 == 0
  end
end
print(pairs)

# With Float32, texts, a struct, and a turn that ends early.
cells = [Cell.new(0.5), Cell.new(1.5), Cell.new(2.25)]
let weight: Float32 = 1.0
best = -1.0
letters = 0
parallel for i in 0...cells.length
  weight += cells[i].weight
  next if i == 1

  best = [best, cells[i].weight.to_f].max
  letters += "#{i}: #{cells[i].weight}".length
end
print(weight, best, letters)

# No turn, and turns down to one.
none = 7
parallel for i in 3...3
  none += 1
end
parallel for i in 3..3
  none += 10
end
parallel for i in 3..1
  none += 100
end
print(none)

# An error leaves the totals as they were.
kept = 3
try
  parallel for i in 0...2000
    kept += 1
    throw "turn #{i}" if i >= 1500
  end
catch e
  print(kept, e)
end

# A variable of the turn with the name of no total, and one that hides it.
parallel for i in 0...10
  let part = 0
  part += i
  kept += part
end
print(kept)

# Zeros keep their sign, and infinities are infinite.
zero = -0.0
parallel for i in 0...2000
  zero += -0.0
end
low = 1.0 / 0.0
parallel for i in 0...2000
  low = [low, i.to_f].min
end
print(zero, low)
