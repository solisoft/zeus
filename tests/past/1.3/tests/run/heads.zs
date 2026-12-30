# Tables of rows that a loop fills from some place on, as a language model keeps
# what it has read. The program looks before the loop if they stay in their table.
struct Kept
  rows: Float32[]
  turned: Float32[]
  most: Int
end

# The two halves of a row, by parts of four numbers.
def turn(kept: Kept, x: Float32[], groups: Int, from: Int, count: Int)
  most = kept.most
  out = kept.turned
  gpu for g in 0...groups
    for t in 0...count
      for part in 0...4
        at = (t * groups + g) * 32 + part * 4
        to = ((g * most + from + t) * 8 + part) * 4
        for i in 0...4
          out[to + i] = x[at + i] * 2 - x[at + 16 + i]
          out[to + 16 + i] = x[at + 16 + i] + part
        end
      end
    end
  end
end

def keep_rows(kept: Kept, x: Float32[], groups: Int, wide: Int, from: Int, count: Int)
  most = kept.most
  rows = kept.rows
  gpu for g in 0...groups
    for t in 0...count
      for i in 0...wide
        rows[(g * most + from + t) * wide + i] = x[(t * groups + g) * wide + i]
      end
    end
  end
end

def told(xs: Float32[]) -> Float
  sum = 0.0
  for i in 0...xs.length
    sum += xs[i].to_f * (i % 13 + 1)
  end
  sum
end

groups = 3
let kept = Kept.new(
  rows: Array.new(groups * 20 * 32, 0),
  turned: Array.new(groups * 20 * 32, 0),
  most: 20
)
seen = 0
for count in [7, 1, 0, 12]
  let x: Float32[] = Array.new(count * groups * 32, 0)
  for i in 0...x.length
    x[i] = (i * 7 % 23 - seen).to_f32
  end
  keep_rows(kept, x, groups, 32, seen, count)
  turn(kept, x, groups, seen, count)
  # The cores write one number between two loops: the card has to get it.
  kept.rows[seen * 32] = 100
  keep_rows(kept, x, groups, 32, seen, [count, 1].min)
  kept.turned[5] += 1
  seen += count
  print(seen, told(kept.rows), told(kept.turned), kept.rows[0], kept.turned[5])
end
# Nothing to write, so nothing goes out of the table.
keep_rows(kept, kept.turned, groups, 32, 99, 0)
print(kept.rows[19 * 32], kept.rows[20 * 32])
