# The texts of values that Soli does not have, or shows in another way.
enum Shape
  Circle(r: Float)
  Empty
  Named(name: String, at: Int?)
end

struct Tree<T>
  value: T
  kids: Tree<T>[]
end

struct Money
  cents: Int

  def to_s -> String
    "#{@cents / 100} euros"
  end
end

# One that changes the value does not show it.
struct Loud
  n: Int

  def to_s -> String
    @n += 1
    "loud"
  end
end

struct Quiet
  n: Int

  def inspect -> String
    "Q"
  end
end

def show<T>(x: T) -> String
  "<#{x}> #{x.inspect}"
end

print(Shape.Circle(1.5), Shape.Empty, Shape.Named("a", nil), [Shape.Named("b", 2)])
print([Shape.Empty] == [Shape.Empty], [Shape.Circle(1.0)] == [Shape.Circle(2.0)])
t = Tree.new(1, [Tree.new(2, []), Tree.new(3, [Tree.new(4, [])])])
print(t)
print(t == t, t == Tree.new(1, []), [t] == [t])
print(Tree.new("a", []), Tree.new([1], [Tree.new([2], [])]))
print(Money.new(250), [Money.new(250)], {"m": Money.new(199)}, Money.new(250).inspect)
print(Loud.new(1), Quiet.new(1), Quiet.new(1).inspect, [Quiet.new(1)])

let gaps: Int?[] = [nil, 1]
let none: Int[]? = nil
let some: Int[]? = [1]
print(gaps, gaps.inspect, gaps.join("|"), gaps == [nil, 1], gaps == [nil, 2], none.inspect, some.inspect)
print(none == [1], some == [1], none == nil, some != nil)
let holes: Hash<String, Int?> = {"a": nil}
let other: Hash<String, Int?> = {"b": nil}
let empty: Hash<String, Int> = {}
print(holes, holes.inspect, holes == holes, holes == other, empty, empty == {})

print("q\"uo\\te\t\r\n\u{1}\u{1f}\u{e9}\0\u{7f} \#{x} #x".inspect)
print("\u{e}\u{f}\u{10}".inspect)
print("\u{1f389}".bytesize, "\u{41}\u{000042}")
print("abc".bytes == "abc".bytes, "abc".bytes == [97, 98, 99], "abc".bytes == [], "abc".bytes)
print([0.0 / 0.0] == [0.0 / 0.0], [0.5.to_f32], [0.0] == [-0.0])
print(show([1]), show("a"), show(2), show({1: [2]}), show(Shape.Empty), show(gaps))

# A comparison allocates nothing that stays, and works on several cores.
big = Array.new(1000, "word")
same = Array.new(8, 0)
parallel for i in 0...8
  arena
    copy = big.map { |w| "#{w}" }
    copy[i] = "other" if i % 2 == 1
    same[i] = 1 if copy == big
  end
end
print(same)
