# Several patterns for one arm, `throw` after `??`, and `|=`.
enum Shape
  Circle(r: Int)
  Square(side: Int)
  Rect(w: Int, h: Int)
  Dot
end

struct T
  x: Int
end

def kind(n: Int) -> String
  match n
    0 | 7 => "end"
    1 | 2 |
    3 if n > 1 => "small"
    -1 | -2 => "under"
    _ => "other"
  end
end

def sides(s: Shape) -> Int
  match s
    Shape.Circle | Shape.Dot => 0
    Shape.Square(_) | Shape.Rect(4, _) => 4
    Shape.Rect(w, h) => w * h
  end
end

def maybe(n: Int?) -> String
  match n
    nil | 0 => "nothing"
    m => "#{m + 1}"
  end
end

def day(name: String) -> Bool
  match name
    "sat" | "sun" => true
    _ => false
  end
end

def first(xs: Int[]) -> Int
  xs.first ?? throw "empty"
end

struct Node
  name: String?

  def title -> String
    n = @name ?? throw "no name in " + "it"
    n.upcase
  end
end

for n in [0, 7, 1, 2, 3, -1, -2, 9]
  print(kind(n))
end
print(sides(Shape.Circle(3)), sides(Shape.Dot), sides(Shape.Square(2)), sides(Shape.Rect(2, 3)))
print(maybe(nil), maybe(0), maybe(4), day("sat"), day("mon"))
print(first([4]), Node.new(name: "a").title)
print(first([]) rescue -1)
let none: Int[] = []
total = [1, 2].map { |x| x + (none.first ?? 3) }
print(total)
x = try
  Node.new(name: nil).title
catch e
  e
end
print(x)
h = {"a": 1}
print(h.get("a") ?? throw "no a")
n = 1
n |= 6
n &= 5
n ^= 1
print(n)
let b: Byte[] = [1, 2]
b[1] = (b[1] | 5).to_byte
print(b)
print([T.new(x: 3), T.new(x: 4)].map { |t| t.x }, [T.new(x: 1)])
print(h.get("b") ?? throw "no b in #{h}" rescue 0)
bits = 5
bits ^= 4
bits |= 2
bits &= 6
print(bits)
grid = [[1, 2], [3, 4]]
grid[1][0] |= 12
grid[1][1] &= 3
print(grid)
