# Each table has room for `most` rows. The new ones go after the `seen` first.
def keep(tables: Int[], most: Int, width: Int, seen: Int, new: Int)
  parallel for t in 0...tables.length / (most * width)
    for row in 0...new
      for i in 0...width
        tables[(t * most + seen + row) * width + i] = t * 10 + seen + row
      end
    end
  end
end

tables = Array.new(2 * 3 * 2, 0)
keep(tables, 3, 2, 0, 1)
keep(tables, 3, 2, 1, 2)
print(tables)
