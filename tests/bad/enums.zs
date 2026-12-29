# Enums, and what a `match` can get wrong.
enum Shape
  Circle(radius: Float)
  Rect(width: Float, height: Float)
  Empty
  circle  #! E0207
  Empty  #! E0207

  def area -> Float
    match self
      Shape.Circle(r) => r,
      _ => 0.0,
    end
  end

  def grow
    self = Shape.Empty  #! E0207
  end

  def variant -> Int  #! E0207
    1
  end
end

enum Nothing  #! E0207
end

enum Tree  #! E0209
  Leaf(value: Int)
  Node(left: Tree, right: Tree)
end

enum Color
  Red
  Green
  Blue
end

enum Lines
  All(names: String[])
end

struct Point
  x: Int
end

def missing(s: Shape) -> Float
  match s  #! E0216
    Shape.Circle(r) => r,
    Shape.Rect(w, h) if w > h => w,
  end
end

def deep(a: Color?) -> Int
  match a  #! E0216
    Color.Red => 1,
    Color.Green => 2,
  end
end

def early(n: Int) -> Int
  x = match n
    0 => return 1,
    _ => begin
      n
    end
  end
  x + 1
end

def never(n: Int) -> Int
  x = match n  #! E0205
    0 => return 1,
    _ => return 2,
  end
  3
end

s = Shape.Circle(1.0)
c = Color.Red
n = 3
let some: Int? = nil

print(Shape.Square(1.0))  #! E0204
print(Shape.Circl(1.0))  #! E0204
print(Shape.new(1.0))  #! E0204
print(Shape.area)  #! E0204
print(Shape.Circle.area)  #! E0203
print(Shape.Circle(1.0, 2.0).area)  #! E0203
print(Shape.Circle("a").area)  #! E0202
print(Shape.Rect(width: 1.0, 2.0, size: 2.0).area)  #! E0204
print(s.radius)  #! E0204
print(s.size)  #! E0204
s.radius = 2.0  #! E0204
t = s.with(radius: 2.0)  #! E0204
print(s)  #! E0202
print(s == c)  #! E0202
print(s < s)  #! E0202
print(Lines.All([]) == Lines.All([]))  #! E0202

match n  #! E0216
  1 => print("a"),
end
match n
  1 => print("a"),
  1 => print("b"),  #! E0216
  k => print(k),
  _ => print("c"),  #! E0216
end
match n > 2  #! E0216
  true => print("a"),
end
match some  #! E0216
  5 => print("five"),
  nil => print("nil"),
end
match some
  v => print(v),  #! E0215
end
match n
  nil => print("nil"),  #! E0215
  _ => print("x"),
end
match n
  "a" => print("a"),  #! E0202
  _ => print("x"),
end
match s
  Color.Red => print("a"),  #! E0202
  Point.new(x) => print(x),  #! E0202
  Shapes.Circle(r) => print(r),  #! E0201
  Shape.Circl(r) => print(r),  #! E0204
  Shape.Rect(w) => print(w),  #! E0203
  Shape.Empty(w) => print(w),  #! E0203
  Shape.Rect(w, w) => print(w),  #! E0207
  _ => print("x"),
end
match n
  c => print("a"),  #! E0207
end
match s
  Shape.Circle(r) => r += 1.0,  #! E0207
  _ => n += 1,
end
match n
  1 => "one",  #! E0208
  _ => print("x"),
end
a = match n
  1 => "one",
  _ => 2,  #! E0202
end
b = if n > 2  #! E0205
  3
end
d = case n  #! E0205
when 1 then "a"
end
case n
when "a" then print("a")  #! E0202
end
print(r)  #! E0201
