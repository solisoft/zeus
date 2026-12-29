struct Box
  xs: Int[]
end

def fill(xs: Int[], i: Int)
  xs[i] = 1
end

def deep(xs: Int[], i: Int)
  fill(xs, i)
end

def show(i: Int)
  print(i)
end

n = 100
xs = Array.new(n, 0)
rows = [[1], [2]]
h = {"a": 1}
b = Box.new(xs: xs)
parallel for i in 0...n
  xs[i + 1] = i  #! E0214
end
parallel for i in 0...n
  fill(xs, i)  #! E0214
end
parallel for i in 0...n
  deep(xs, i)  #! E0214
end
parallel for i in 0...n
  xs.push(i)  #! E0214
end
parallel for i in 0...n
  h["b"] = i  #! E0214
end
parallel for i in 0...n
  h.delete("a")  #! E0214
end
parallel for i in 0...n
  show(i)  #! E0214
end
parallel for i in 0...n
  print(i)  #! E0214
end
parallel for i in 0...n
  zs = xs
  zs[i] = 1  #! E0214
end
parallel for i in 0...n
  b.xs[i] = 3  #! E0214
end
parallel for i in 0...2
  row = rows[i]
  row[0] = 3  #! E0214
end
parallel for i in 0...n
  swap(xs, i, 0)  #! E0214
end
parallel for i in 0...n
  parallel for j in 0...n
    xs[j] = 1  #! E0214
  end
end
