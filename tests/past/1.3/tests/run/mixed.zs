# Lines where the graphics card and the cores both work on the same arrays.

# A loop of the card, and a number for the cores.
def work(a: Int[], n: Int, p: Int) -> Int
  gpu for i in 0...n
    a[i] = (a[i] * 2 + p) % 1000
  end
  p + 1
end

def made(a: Int[], n: Int) -> Int[]
  let out: Int[] = Array.new(n, 0)
  gpu for i in 0...n
    out[i] = a[i] + i % 3
    a[i] = a[i] - 1
  end
  out
end

# Those that follow stay on the cores.
def total(xs: Int[]) -> Int
  out = 0
  for x in xs
    out += x
  end
  out
end

def spoil(xs: Int[]) -> Int
  xs[0] = 1000
  xs[1]
end

def same(xs: Int[]) -> Int[]
  xs
end

def again(turns: Int, block: Fn(Int) -> Int) -> Int
  out = 0
  for i in 0...turns
    out = out ^ block(i)
  end
  out
end

struct Box
  a: Int[]
  b: Int[]
  turns: Int

  def step(n: Int) -> Int[]
    xs = @a
    ys = @b
    gpu for i in 0...n
      ys[i] = (xs[i] + ys[i]) % 1000
    end
    @turns += 1
    @b
  end
end

n = 200
let a: Int[] = Array.new(n, 5)
let b: Int[] = Array.new(n, 3)

# After a block that ran on the card, the line reads what is there now.
got = a[0] ^ again(2) do |turn|
  swap = a
  a = b
  b = swap
  work(a, n, turn)
end ^ a[0]
print(got, a[0], b[0])
got = again(2) do |turn|
  work(a, n, turn)
end + a[0]
print(got)
print(again(2) { |turn| work(a, n, turn) }, a[1])
print(again(again(1) { |turn| work(a, n, turn) } + a[0] % 3) { |turn| work(b, n, turn) } + b[0])

# What a function of the card gives goes to one of the cores.
print(total(made(a, n)) + a[0])
print(total(made(a, n)) + total(made(b, n)) + total(a))
print(spoil(made(a, n)), made(a, n)[3])
print(spoil(same(made(a, n))))
print(work(a, n, 3) + a[0] + work(a, n, 4) + a[1])
print(work(a, n, a[2]) + work(a, n, a[3]))
print([made(a, n), a][1][0], made(a, n).sum + (a.max ?? 0))
if total(made(a, n)) > a[0] and work(a, n, 1) == 2 and a[5] > 0
  print(a[1])
end

# The same with arrays that stay in a struct.
box = Box.new(a: a, b: b, turns: 0)
print(total(box.step(n)) + box.b[4])
print(spoil(box.step(n)) + box.b[0])
print(total(box.step(n)), box.step(n)[0], a[0], box.a[0])
print(spoil(same(box.step(n))) + box.step(n)[0], b[0])
box.step(n)[2] = 9
print(box.step(n)[2], box.b[2], box.turns)

# A variable that the line sets.
a = made(a, n)
a = same(made(made(a, n), n))
print(a[0], total(a))
b[0] = total(made(b, n)) + b[0]
print(b[0], b[1])
c = made(a, n).map { |x| (x * work(a, n, 1) + a[0]) % 1000 }
print(total(c), total(a.map { |x| x % 100 }))
