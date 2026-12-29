# What holds other values: its text, and `==`.
struct Point
  x: Int
  y: Float
  name: String?
end

struct Line
  from: Point
  parts: Int[]
end

a = Point.new(x: 1, y: 2.5, name: "n")
b = Point.new(x: 1, y: 2.5, name: nil)
print([1, 2], ["a", "b"], [1.5, 2.0], [true, false])
print("#{[[1], [2, 3]]} #{["a", "b\t"]}")
print({"a": 1}, {1: "x"}, {"b": [2, 3], "c": [4]})
print(a, b, [a, b])
print(Line.new(from: a, parts: [1, 2]))
print([1, 2].to_s + "|", a.to_s == "#{a}")
print([1, 2].inspect, ["a"].inspect, "a".inspect, 1.inspect, 2.5.inspect, true.inspect)
print({"a": "b"}.inspect, a.inspect)

print([1, 2] == [1, 2], [1, 2] == [2, 1], [1] == [1, 2], [1] != [1])
print(["a", "b"] == ["a", "b"], ["a"] == ["b"], [[1], [2]] == [[1], [2]], [[1]] == [[2]])
print({"a": 1, "b": 2} == {"b": 2, "a": 1}, {"a": 1} == {"a": 2}, {"a": 1} == {"b": 1}, {"a": 1} != {"a": 1})
print([a] == [a], [a] == [b], {"p": a} == {"p": a})
print(Line.new(from: a, parts: [1]) == Line.new(from: a, parts: [1]))
print(Line.new(from: a, parts: [1]) == Line.new(from: a, parts: [2]))
print([[1, 2], [3]].includes?([3]), [[1], [2]].index_of([2]), [[1], [2], [1]].count([1]))
print([[1, 2], [3]].join("; "), "\u{5a}\u{65}\u{fa}s")
