# Enums, `match`, `case`, and an `if` that gives a value.
enum Token
  Number(value: Float)
  Name(text: String)
  Sign(code: Byte)
  Text(text: String, quotes: Int)
  Last
end

enum Shape
  Circle(radius: Float), Rect(width: Float, height: Float), Empty

  def area -> Float
    match self
      Shape.Circle(r) => 3.0 * r * r,
      Shape.Rect(w, h) if w == h => w * w,
      Shape.Rect(w, h) => w * h,
      Shape.Empty => 0.0,
    end
  end

  def twice -> Shape
    match self
      Shape.Circle(r) => Shape.Circle(r * 2.0),
      Shape.Rect(w, h) => Shape.Rect(w * 2.0, h * 2.0),
      _ => self,
    end
  end
end

# One that holds others like itself, in an array.
enum Tree
  Leaf(value: Int)
  Node(parts: Tree[])

  def sum -> Int
    match self
      Tree.Leaf(n) => n,
      Tree.Node(parts) => begin
        total = 0
        for t in parts
          total += t.sum
        end
        total
      end
    end
  end
end

enum Light
  Red
  Green
  Orange

  def next -> Light
    match self
      Light.Red => Light.Green,
      Light.Green => Light.Orange,
      Light.Orange => Light.Red,
    end
  end
end

struct Lamp
  light: Light
  power: Float?
end

# Names each token.
def label(t: Token) -> String
  match t
    Token.Number(v) if v > 100.0 => "big",
    Token.Number(v) => "number #{v}",
    Token.Name("if") => "word",
    Token.Name(n) => "name #{n}",
    Token.Text(_, 1) => "a letter",
    Token.Text => "text",
    Token.Sign(c) => "sign #{c}",
    Token.Last => "last",
  end
end

def tokens(s: String) -> Token[]
  let out: Token[] = []
  i = 0
  while i < s.bytesize
    c = s.byte(i)
    start = i
    i += 1
    case c
    when 32, 10 then next
    when 48..57
      while i < s.bytesize && s.byte(i) >= 48 && s.byte(i) <= 57
        i += 1
      end
      value = 0
      for k in start...i
        value = value * 10 + s.byte(k) - 48
      end
      out.push(Token.Number(value.to_f))
    when 97..122
      while i < s.bytesize && s.byte(i) >= 97
        i += 1
      end
      out.push(Token.Name(s.byteslice(start, i - start)))
    else
      out.push(Token.Sign(c.to_byte))
    end
  end
  out.push(Token.Last)
  out
end

def first_name(all: Token[]) -> String?
  for t in all
    name = match t
      Token.Name(n) => n,
      Token.Last => break,
      _ => next,
    end
    return name if name != "if"
  end
  nil
end

def sign(n: Int) -> String
  case
  when n < 0 then "-"
  when n > 0 then "+"
  else "0"
  end
end

def count<T>(all: T[], one: T) -> Int
  n = 0
  for x in all
    n += 1 if x == one
  end
  n
end

all = tokens("if x1 + 250 # 7")
for t in all
  print(label(t))
end
print(label(Token.Text("a", 1)), label(Token.Text("ab", 2)))
print(first_name(all) ?? "none", first_name([Token.Last]) ?? "none")

shapes = [Shape.Circle(1.0), Shape.Rect(2.0, height: 3.0), Shape.Empty, Shape.Rect(2.0, 2.0)]
for s in shapes
  print(s.variant, s.area, s.twice.area)
end
print(count(shapes, Shape.Empty), count(shapes, Shape.Rect(2.0, 3.0)), count(["a", "b", "a"], "a"))
shapes[2] = shapes[0].twice
print(shapes[2] == Shape.Circle(2.0), shapes[2] != Shape.Circle(1.0))

tree = Tree.Node([Tree.Leaf(1), Tree.Node([Tree.Leaf(20), Tree.Leaf(300)]), Tree.Node([])])
print(tree.sum)

light = Light.Orange
for i in 0..3
  light = light.next
end
print(light.variant, light == Light.Red)

for lamp in [Lamp.new(Light.Red, nil), Lamp.new(Light.Green, 0.5), Lamp.new(Light.Green)]
  match lamp.power
    nil => print("off"),
    0.5 => print("half"),
    p => print(p * 2.0),
  end
end
lamp = Lamp.new(Light.Red, 1.5)
print(lamp == Lamp.new(Light.Red, 1.5), lamp == lamp.with(power: nil), lamp != Lamp.new(Light.Green, 1.5))

let found: Token? = all.find { |t| t == Token.Number(250.0) }
print(match found
  nil => "nothing"
  Token.Number(v) => "found #{v}"
  t => t.variant
end)

n = 12
let half: Int? = if n % 2 == 0
  n / 2
else
  nil
end
size = if n > 100
  "large"
elsif n > 10
  "medium"
else
  "small"
end
print(half ?? 0, size, sign(-5), sign(0), sign(5))
print([1, 2, 3].map do |x|
  case x
  when 1 then "one"
  else match x
    2 => "two",
    _ => "?",
  end
  end
end.length)
flags = [true, false].map { |b|
  match b
    true => "yes",
    false => "no",
  end
}
print(flags[0], flags[1])

# A text made in an arena can only leave it as a number or a name.
kinds = 0
arena
  let some: Token[] = []
  for i in 0...3
    some.push(Token.Name("n#{i}"))
  end
  for t in some
    match t
      Token.Name(name) => kinds += name.bytesize,
      _ => kinds += 100,
    end
  end
end
print(kinds)
