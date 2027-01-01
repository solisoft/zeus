# What compares equal keeps its order, however many there are: a short array and
# a long one are not sorted in the same way.
struct Row
  key: Int
  place: Int
end

def moved(n: Int, step: Int) -> Int
  let rows: Row[] = []
  for i in 0...n
    rows.push(Row.new(key: i * 7 % 3 * step, place: i))
  end
  sorted = rows.sort_by { |r| r.key }
  wrong = 0
  for i in 1...n
    a = sorted[i - 1]
    b = sorted[i]
    wrong += 1 if a.key > b.key or a.key == b.key and a.place > b.place
  end
  wrong
end

for n in [2, 10, 17, 40, 255, 256, 1000, 5000]
  print(n, moved(n, 1), moved(n, 1000000007))
end
