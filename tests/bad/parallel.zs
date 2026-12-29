struct Tree
  value: Int
  below: Tree[]
end

struct Leaf
  cells: Int[]
  leaves: Leaf[]
end

def each_one(xs: Int[], f: Fn(Int) -> Int)
  parallel for i in 0...xs.length
    xs[i] = f(i)  #! E0214
  end
end

def search(xs: Int[]) -> Int
  parallel for i in 0...xs.length
    return i if xs[i] == 3  #! E0206
  end
  parallel for i in 0...xs.length
    for x in xs
      break if x == 2
    end
    break if xs[i] == 3  #! E0206
  end
  0
end

def total(xs: Int[]) -> Int
  xs.sum
end

n = 100
xs = Array.new(n, 0)
ys = Array.new(n, 0)
names = Array.new(n, "")
sum = 0
parallel for i in 0...n
  sum = i  #! E0214
end
parallel for i in 0...n
  ys.each { |y| sum = [y, sum].min }  #! E0214
end
parallel for i in 0...n
  sum += i
  xs[i] = sum  #! E0214
end
parallel for i in 0...n
  sum += i  #! E0214
  sum *= 2  #! E0214
end
word = ""
parallel for i in 0...n
  word += "a"  #! E0214 E0301
end
parallel for i in 0...n
  sum += sum  #! E0214
end
parallel for i in 0...n
  sum /= 2  #! E0214
end
parallel for i in 1...n
  xs[i] = xs[i - 1]  #! E0214
end
parallel for i in 0...n
  xs[i] = total(xs)  #! E0214
end
parallel for i in 0...n
  names[i] = "n#{i}"  #! E0302
end
parallel for i in 0...n
  i = 3  #! E0207
end
parallel for i in 0...n
  t = i
  t += 1
  ys[i] = t + tt  #! E0201
end

def mark(out: Tree[], n: Int[], trees: Tree[])
  parallel for i in 0...out.length
    out[i].value = trees[0].below.length  #! E0214
  end
  parallel for i in 0...n.length
    n[i] = trees[0].below[i].value
  end
end

def rows(out: Int[], trees: Leaf[])
  parallel for i in 0...out.length
    out[i] = trees[i].cells[0] + trees[0].leaves.length  #! E0214
  end
end
