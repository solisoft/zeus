# Enums for any type, and methods that change what they do not know.
enum Result<T>
  Ok(value: T)
  Failed(message: String)

  def or(other: T) -> T
    match self
      Result.Ok(v) => v
      Result.Failed(_) => other
    end
  end

  def map<U>(f: Fn(T) -> U) -> Result<U>
    match self
      Result.Ok(v) => Result.Ok(f(v))
      Result.Failed(m) => Result.Failed(m)
    end
  end
end

enum Tree<T>
  Leaf
  Node(place: Int, value: T)
end

struct Counter
  n: Int

  def up
    @n += 1
  end
end

struct Quiet
  n: Int

  def up
    print("quiet")
  end
end

struct Box<T>
  value: T

  def bump
    @value.up
  end

  def twice
    @bump
    @bump
  end
end

struct Outer<T>
  inner: Box<T>

  def bump
    @inner.twice
  end
end

struct Node<T>
  value: T
  next: Node<T>[]
end

struct Map<K, V>
  keys: K[]
  values: V[]
  index: Hash<K, Int>

  def set(k: K, v: V)
    i = @index.get(k)
    if i == nil
      @index[k] = @keys.length
      @keys.push(k)
      @values.push(v)
    else
      @values[i] = v
    end
  end

  def get(k: K) -> V?
    i = @index.get(k)
    if i != nil
      @values[i]
    else
      nil
    end
  end
end

def parse(s: String) -> Result<Int>
  try
    return Result.Ok(int(s))
  catch e
    return Result.Failed("bad #{s}")
  end
end

for s in ["12", "x"]
  match parse(s)
    Result.Ok(n) => print("ok", n)
    Result.Failed(m) => print("failed", m)
  end
  print(parse(s).or(-1), parse(s).map { |n| n.to_s + "!" }.or("none"))
end
c = Outer.new(Box.new(Counter.new(1)))
c.bump
print(c.inner.value.n)
q = Outer.new(Box.new(Quiet.new(1)))
q.bump
let l: Node<Int> = Node.new(1, [Node.new(2, [])])
print(l.next[0].value, l.next[0].next.length)
let m: Map<String, Float> = Map.new([], [], {})
m.set("a", 1)
m.set("b", 2.5)
m.set("a", 7)
print(m.get("a") ?? 0.0, m.get("c") ?? -1.0, m.keys.join(","))
let g: Tree<Int> = Tree.Leaf
print(g == Tree.Leaf, Tree<String>.Node(3, "a").variant)
let stacks: Box<Int[]>[] = [Box.new([1, 2]), Box.new([3])]
print(stacks[0].value.length, stacks.map { |b| b.value.sum }.sum)
