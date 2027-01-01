struct Point
  x: Int
  name: String?
end

points = [Point.new(1, "a"), Point.new(2, nil)]
print(points)
print({"a": [1, 2], "b": [3]})
print(points[0] == Point.new(1, "a"), [1, 2] == [2, 1])

names = ["Ada", "Alan"]
print(names, names.inspect)
