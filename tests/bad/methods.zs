struct Counter
  n: Int
  name: String

  def next -> Int
    @n += 1
    @n
  end

  def rename(s: String)
    @name = "<#{s}>"
  end

  def add_to(xs: Int[])
    xs.push(@n)
  end

  def with(x: Int)  #! E0207
  end

  def n  #! E0207
  end

  def next -> Int  #! E0207
    1
  end

  def lost(f: Fn(Int) -> Void)
    @n += 1
    f(@n)
  end

  def bad
    x = name  #! E0201 `@name`
    @oops = 3  #! E0204
    @next = 3  #! E0207
    self = Counter.new(1, "a")  #! E0207
    rename("x")  #! E0201 `@rename`
    missing()  #! E0201
  end

  def none -> Int  #! E0205
    @n += 1
  end

  def return_short -> Int
    return if @n > 0  #! E0202

    @n
  end
end

struct Pair
  a: Counter
  b: Counter
end

def f(x: Int)
  @x = 1  #! E0201
  self.x = 1  #! E0201
end

c = Counter.new(1, "a")
let b: Int = Counter.new(1, "a").next  #! E0207
Counter.new(1, "a").rename("b")  #! E0207
Counter.next  #! E0204
c.renam("x")  #! E0204 `rename`
rename("x")  #! E0201
c.rename(s: "x")  #! E0101
c.rename(1)  #! E0202
c.rename  #! E0203
c.rename = 3  #! E0207
c.n.next  #! E0204
c.lost { |x| c.n = x }  #! E0207
x = c.rename("x")  #! E0202

# A value that a method keeps must live as long as the one it runs on.
arena
  c.rename("b")  #! E0301
  c.next
  d = c
  d.rename("b")
end

for each in [c]
  each.next  #! E0207
  print(each.n)
end

let maybe: Counter? = nil
maybe = c if c.n > 1
maybe.next  #! E0215

cs = [c, c]
xs = [0, 0]
parallel for i in 0...2
  cs[i].next
  c.next  #! E0214
  cs[0].next  #! E0214
end
