# A turn writes a column of a table: one element of each row.
struct Table
  rows: Int
  columns: Int
  all: Float[]

  def turned -> Table
    rows = @rows
    columns = @columns
    from = @all
    let to: Float[] = Array.new(rows * columns, 0)
    parallel for i in 0...rows
      for j in 0...columns
        to[j * rows + i] = from[i * columns + j]
      end
    end
    Table.new(rows: columns, columns: rows, all: to)
  end
end

let numbers: Float[] = Array.new(6, 0)
for i in 0...6
  numbers[i] = i.to_f
end
table = Table.new(rows: 2, columns: 3, all: numbers)
print(table.turned)
print(table.turned.turned == table)

# Reading its own column is right too, and the total is that of one core.
def smoothed(xs: Int[], wide: Int, high: Int) -> Int
  sum = 0
  parallel for x in 0...wide
    for y in 1...high
      at = y * wide + x
      xs[at] += xs[(y - 1) * wide + x]
      sum += xs[at] % 7
    end
  end
  sum
end

let xs: Int[] = Array.new(300 * 200, 0)
for i in 0...xs.length
  xs[i] = i % 13
end
print(smoothed(xs, 300, 200), xs.sum)

# The width can be a number, or a product.
let grid: Int[] = Array.new(24, 0)
parallel for i in 0...4
  for j in 0...3
    grid[8 * j + i] = i + 10 * j
  end
end
print(grid)
