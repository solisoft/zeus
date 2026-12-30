# Arrays in the fields of a struct: the cores write some of them between two loops
# of the card, and only read the others.
struct Table
  cells: Float32[]
  rows: Int

  def row(out: Float32[], at: Int, n: Int)
    for i in 0...@rows
      out[at + i] = @cells[n * @rows + i]
    end
  end

  def set(i: Int, x: Float32)
    @cells[i] = x
  end
end

struct Pair
  a: Float32[]
  b: Float32[]
end

struct Model
  table: Table
  pair: Pair
  more: Float32[]

  def go(n: Int)
    @table.row(@pair.a, 2, n)
    double(@pair.a, @pair.b)
    add(@table.cells, @more)
    @table.row(@more, 0, n)
    add(@pair.b, @more)
  end

  # What a turn changes in one field, through another name.
  def through(n: Int)
    pair = @pair
    pair.a[n] += 3
    add(@pair.a, @more)
    cells = @table.cells
    cells[n] = 7
    add(@table.cells, @more)
    @table.set(n + 1, 9)
    add(@table.cells, @pair.b)
    @more[0] = @table.cells[n] + @pair.b[n]
    add(@more, @pair.a)
  end
end

def double(x: Float32[], y: Float32[])
  gpu for i in 0...x.length
    y[i] = x[i] * 2 + y[i]
  end
end

def add(x: Float32[], y: Float32[])
  gpu for i in 0...x.length
    x[i] = x[i] + y[i % 64]
  end
end

def set(p: Pair, i: Int, x: Float32)
  p.a[i] = x
end

def longest(p: Pair) -> Int
  [p.a.length, p.b.length].max
end

def filled(n: Int, by: Int) -> Float32[]
  let xs: Float32[] = Array.new(n, 0)
  for i in 0...n
    xs[i] = (i * by % 11 - 5).to_f32
  end
  xs
end

pair = Pair.new(a: filled(1000, 3), b: filled(1000, 5))
for n in 0...3
  double(pair.a, pair.b)
  pair.a[n] = 5
  double(pair.a, pair.b)
  set(pair, 7, n + 10)
  double(pair.a, pair.b)
  same = pair
  same.b[3] = 100
  double(pair.a, pair.b)
  one = pair.b
  one[4] += 1
  double(pair.a, pair.b)
  pair.b[longest(pair) - 1] = pair.a[n + 1]
end
print(pair.b[0], pair.b[1], pair.b[3], pair.b[4], pair.b[7], pair.b[9], pair.b[999])

model = Model.new(table: Table.new(cells: filled(640, 7), rows: 64), pair: pair, more: filled(1000, 2))
for n in 0...4
  model.go(n)
  model.through(n)
end
for xs in [model.table.cells, model.pair.a, model.pair.b, model.more]
  sum = 0.0
  for i in 0...xs.length
    sum += xs[i].to_f * (i % 7 + 1) / 1024
  end
  print(xs[0], xs[5], xs[xs.length - 1], sum.round(3))
end
