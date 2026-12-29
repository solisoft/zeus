enum Shape
  Circle(radius: Float)
  Rect(width: Float, height: Float)
  Empty

  def area -> Float
    match self
      Shape.Circle(r) => 3.0 * r * r,
      Shape.Rect(w, h) => w * h,
      Shape.Empty => 0.0,
    end
  end
end

shapes = [Shape.Circle(2.0), Shape.Rect(width: 2.0, height: 3.0), Shape.Empty]
for s in shapes
  print(s.variant, s.area)
end
print(shapes[0] == Shape.Circle(2.0))

age = {"ada": 36}.get("bob")
print(match age
  nil => "unknown",
  0 => "newborn",
  n if n < 18 => "minor",
  n => "#{n} years old",
end)
