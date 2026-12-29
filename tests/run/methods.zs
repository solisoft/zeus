# Methods of structs: what they read, what they change, and where it goes.
struct Point
  x: Float
  y: Float

  def dist(o: Point) -> Float
    dx = @x - o.x
    dy = @y - o.y
    (dx * dx + dy * dy).sqrt
  end

  def move(dx: Float, dy: Float)
    @x += dx
    @y += dy
  end

  def right(by: Float)
    @move(by, 0.0)
  end

  def text -> String
    "(#{@x}, #{self.y})"
  end
end

struct Rng
  state: Int

  # The name of a keyword is fine here.
  def next -> Int
    @state = (@state * 1103515245 + 12345) % 2147483648
    @state
  end

  def below(n: Int) -> Int
    @next % n
  end
end

struct Ball
  at: Point
  rng: Rng
  name: String

  # Changes two of its fields, through their own methods.
  def shake -> Float
    @at.move((@rng.below(3) - 1).to_f, 1.0)
    @at.x
  end

  def _secret -> Int
    @rng.state
  end

  def tell -> String
    "#{@name} #{@at.text} #{@_secret}"
  end
end

struct Bag
  items: Int[]
  count: Int
  label: String?

  def add(x: Int) -> Bool
    return false if x < 0

    @items.push(x)
    @count += 1
    true
  end

  def fill(n: Int)
    while @count < n
      @add(@count * 2)
    end
  end

  def each_item(f: Fn(Int) -> Void)
    @items.each { |x| f(x) }
  end

  def best<T>(score: Fn(Int) -> T) -> Int
    top = @items[0]
    for x in @items
      top = x if score(x) > score(top)
    end
    top
  end

  def empty? -> Bool
    @count == 0
  end

  def reset
    @items = []
    @count = 0
    @label = nil
  end

  def name_it(s: String)
    @label ??= s
  end
end

struct Step
  n: Int

  def up(by: Int) -> Int
    @n += by
    @n
  end

  def sum(a: Int, b: Int) -> Int
    @n + a + b
  end
end

def total(b: Bag) -> Int
  other = b
  other.add(1000)
  b.items.sum
end

p = Point.new(3.0, 4.0)
print(p.dist(Point.new(0.0, 0.0)))
p.move(1.0, 1.0)
p.right(0.5)
print(p.text)
print(Point.new(1.0, 2.0).text)

r = Rng.new(42)
print(r.next, r.next())
print(r.below(10) + r.next % 7)

# In an array, and in a hash.
balls = [Ball.new(p, Rng.new(1), "a"), Ball.new(p, Rng.new(2), "b")]
for i in 0...2
  balls[i].shake
  print(balls[i].shake)
  print(balls[i].tell)
end
named = {"b" => balls[1]}
named["b"].at.move(100.0, 0.0)
print(named["b"].tell)
print(balls[1].tell)

# A variable has its own copy, and arrays are shared as always.
bag = Bag.new([], 0)
print(bag.empty?, bag.add(3), bag.add(-1), bag.add(9))
bag.each_item { |x| print(x) }
print(bag.best { |x| 0 - x }, bag.best { |x| x.to_f })
bag.fill(5)
print(total(bag), bag.count, bag.items.length)
other = bag
other.reset
print(other.empty?, bag.count)
bag.name_it("first")
bag.name_it("second")
print(bag.label ?? "none")

# Inside an arena, on a value from outside.
arena
  bag.add(100)
  print(bag.count)
end

let maybe: Bag? = nil
maybe = bag if bag.count > 0
if maybe != nil
  maybe.add(1)
  maybe.count += 1
  print(maybe.count, bag.count)
end

# The value is read after the arguments, which run once each, in order.
s = Step.new(1)
print(s.sum(s.up(1), s.up(1)))
steps = [Step.new(10), Step.new(20)]
at = Step.new(-1)
steps[at.up(1)].up(5)
steps[at.up(1)].up(5)
print(steps[0].n, steps[1].n, at.n)
print("#{s.up(1)} #{s.up(1)} #{s.n}")
