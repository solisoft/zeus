# Structs and enums for any type.
struct Stack<T>
  items: T[]

  def push(x: T)
    @items.push(x)
  end

  def pop -> T?
    if @items.length > 0
      @items.pop
    else
      nil
    end
  end

  def size -> Int
    @items.length
  end

  def map<U>(f: Fn(T) -> U) -> Stack<U>
    Stack.new(items: @items.map { |x| f(x) })
  end
end

struct Pair<A, B>
  first: A
  second: B

  def swapped -> Pair<B, A>
    Pair.new(@second, @first)
  end
end

struct Counter
  n: Int

  def up
    @n += 1
  end
end

struct Box<T>
  value: T
  uses: Int

  def set(x: T)
    @value = x
    @uses += 1
  end
end

struct Many
  all: Box<Counter>
  names: Stack<String>
end

s = Stack.new(items: [1, 2])
s.push(3)
print(s.pop ?? 0, s.size, s.items.sum)
let t: Stack<String> = Stack.new(items: [])
t.push("a")
t.push("b")
print(t.pop ?? "none", t.size)
u = Stack<Float>.new([])
u.push(1)
print(u.items[0])
print(s.map { |x| "<#{x}>" }.items.join(","))
p = Pair.new("a", 2)
q = p.swapped
print(p.first, p.second, q.first, q.second)
b = Box.new(Counter.new(1), 0)
b.value.up
b.set(Counter.new(5))
b.value.up
print(b.value.n, b.uses)
m = Many.new(b, t)
m.all.value.up
m.names.push("z")
print(m.all.value.n, m.names.size, t.size, b.value.n)

def total<T>(s: Stack<T>, f: Fn(T) -> Int) -> Int
  n = 0
  for x in s.items
    n += f(x)
  end
  n
end

print(total(s) { |x| x * 10 }, total(t) { |x| x.length })
