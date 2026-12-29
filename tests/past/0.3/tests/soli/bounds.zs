# A loop checks its indexes once before it starts when it can. These are the
# cases where the answer could change.
def copy(to: Int[], from: Int[], n: Int)
  for i in 0...n
    to[i] = from[i] if i < from.length
  end
end

def drop(xs: Int[])
  xs.pop
end

def text(xs: Int[]) -> String
  xs.reduce(fn(t, x) "#{t}#{x} ", "")
end

to = [0, 0, 0, 0, 0]
copy(to, [1, 2, 3], 5)
print(text(to))
copy(to, [9, 9, 9, 9, 9, 9], 2)
print(text(to))
copy(to, [], 0)

# The array changes in the loop.
xs = [1, 2, 3, 4]
ys = [10, 20, 30, 40, 50, 60]
seen = ""
for i in 0...4
  seen = "#{seen}#{xs[i]} "
  xs = ys if i == 1
end
print(seen)

# It gets shorter, or longer.
total = 0
for i in 0...6
  break if i >= ys.length
  total += ys[i]
  ys.pop
end
print(total, ys.length)
for i in 0...3
  break if i >= ys.length
  total += ys[i]
  drop(ys)
end
print(total, ys.length)
for i in 0...3
  ys.push(i)
  ys[i] += 1
end
print(text(ys))

# A first number below 0, and the largest ones.
from = -2
hits = 0
for i in from...3
  hits += to[i] if i >= 0
end
print(hits)
