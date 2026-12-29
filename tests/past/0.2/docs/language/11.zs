struct Point
  x: Float
  y: Float
end

a = Point.new(1.0, 2.0)
b = Point.new(x: 3.0, y: 4.0)
moved = a.with(x: 10.0)
b.y += 1.0
copy = b
copy.x = 0.0
print(a.x, moved.x, moved.y)
print(b.x, b.y, copy.x)
