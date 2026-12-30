# Arrays that stay on the graphics card between its loops, inside structs and
# other arrays: the cores have to see what it wrote, and it what they wrote.
struct Layer
  weights: Float32[]
  steps: Int[]

  def total -> Float
    sum = 0.0
    for x in @weights
      sum += x
    end
    sum + @steps[0]
  end

  def lift(by: Float32)
    for i in 0...@weights.length
      @weights[i] = @weights[i] + by
    end
  end
end

struct Net
  first: Layer
  others: Layer[]
  spare: Layer?
  names: String[]
end

def twice(xs: Float32[])
  gpu for i in 0...xs.length
    xs[i] = xs[i] * 2
  end
end

def count_up(xs: Int[], by: Int)
  gpu for i in 0...xs.length
    xs[i] = xs[i] + by
  end
end

def total(xs: Float32[]) -> Float
  sum = 0.0
  for x in xs
    sum += x
  end
  sum
end

def of_layer(l: Layer) -> Float
  total(l.weights) + l.steps[l.steps.length - 1]
end

def of_net(n: Net) -> Float
  sum = of_layer(n.first)
  for l in n.others
    sum += of_layer(l)
  end
  rest = n.spare
  sum += of_layer(rest) if rest != nil
  sum
end

def raise_first(n: Net, by: Float32)
  l = n.others[0]
  l.weights[0] = l.weights[0] + by
end

def layer(size: Int, from: Float32) -> Layer
  let weights: Float32[] = Array.new(size, from)
  let steps: Int[] = Array.new(size, 1)
  Layer.new(weights: weights, steps: steps)
end

one = layer(1000, 0.5)
two = layer(500, 0.25)
three = layer(300, 2)
net = Net.new(first: one, others: [two, three], spare: layer(8, 1), names: ["a", "b"])

# A function reads what is in a struct.
twice(one.weights)
count_up(one.steps, 3)
print(of_layer(one))
print(one.total)
twice(one.weights)
print(of_layer(net.first))

# A method writes it, and the card goes on from there.
one.lift(1)
twice(one.weights)
print(one.total)

# What is in an array of structs.
for l in net.others
  twice(l.weights)
  count_up(l.steps, l.weights.length)
end
print(of_net(net))
raise_first(net, 10)
twice(two.weights)
print(total(two.weights))
twice(net.others[1].weights)
print(of_net(net))

# One that may be missing.
spare = net.spare
if spare != nil
  twice(spare.weights)
  count_up(spare.steps, 7)
end
print(of_net(net))

# Another name for the same array, and a new array in the place of the old one.
same = one.weights
twice(same)
same[1] = 0
print(one.weights[1] + one.weights[0])
twice(one.weights)
print(total(same))
let now = one
for turn in 0...3
  twice(now.weights)
  before = of_layer(now)
  now = layer(10, turn.to_f32) if turn > 0
  count_up(now.steps, turn)
  print("#{before} #{of_layer(now)}")
end

# Lines that only look, between loops that write.
let rows: Float32[][] = [one.weights, two.weights]
for turn in 0...3
  twice(rows[turn % 2])
  sum = 0.0
  for row in rows
    sum += total(row)
  end
  print(sum)
  rows[0][0] = 0 if turn == 1
end
print(rows.map { |row| total(row) }.sum)
copy = one.weights.slice(0, 5)
twice(one.weights)
print("#{copy[1]} #{copy[2]} #{one.weights[2]}")
