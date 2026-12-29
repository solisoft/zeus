# Enums, `match`, `case` and an `if` that gives a value: the same in Soli.
enum Shape
  Circle(radius: Float),
  Rect(width: Float, height: Float),
  Empty

  def area -> Float
    match self
      Shape.Circle(r) => 3.0 * r * r,
      Shape.Rect(w, h) if w == h => w * w,
      Shape.Rect(w, h) => w * h,
      Shape.Empty => 0.0,
    end
  end
end

enum Order
  Waiting,
  Paid(by: String, amount: Int),
  Sent
end

def label(o: Order) -> String
  match o
    Order.Waiting => "waiting",
    Order.Paid("card", n) => "card #{n}",
    Order.Paid(who, n) if n > 100 => begin
      big = "much from "
      big + who
    end,
    Order.Paid(who, _) => "from #{who}",
    Order.Sent => "sent",
  end
end

def kind(n: Int) -> String
  case n
  when 0 then "zero"
  when 1..4, 6 then "small"
  when 10...20
    "teen"
  else "other"
  end
end

def sign(n: Int) -> String
  case
  when n < 0 then "-"
  when n == 0 then "0"
  else "+"
  end
end

for s in [Shape.Circle(2.0), Shape.Rect(2.0, 3.0), Shape.Rect(height: 4.0, width: 4.0), Shape.Empty]
  print("#{s.variant}: #{s.area.to_i}")
end
for o in [Order.Waiting, Order.Paid("card", 5), Order.Paid("Ada", 500), Order.Paid("Ada", 5), Order.Sent]
  print(label(o))
end
print(Order.Paid("a", 1) == Order.Paid("a", 1), Order.Paid("a", 1) == Order.Paid("b", 1), Order.Sent != Order.Waiting)

for n in [0, 1, 4, 5, 6, 10, 19, 20]
  print(kind(n), sign(n - 5))
end

n = 7
size = if n > 5
  "big"
else
  "small"
end
word = match size
  "big" => "grand",
  "small" => "petit",
  other => other,
end
print(size, word)
print([1, 2, 3].map { |x| match x
  2 => "two",
  k => "k#{k}",
end }[1])
