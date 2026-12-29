# fails: `rows` holds `to`: a turn would read what another one writes at 8:3
struct Row
  name: String
  cells: Int[]
end

def shift(to: Int[], rows: Hash<String, Row[]>)
  parallel for i in 1...to.length
    to[i] = rows["b"][0].cells[i - 1]
  end
end

xs = [1, 2, 3]
shift([0, 0, 0], {"a": [Row.new(name: "x", cells: xs)], "b": [Row.new(name: "y", cells: [1, 2])]})
shift(xs, {"b": [Row.new(name: "y", cells: [1, 2]), Row.new(name: "x", cells: xs)]})
