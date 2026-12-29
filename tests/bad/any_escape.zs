struct Stack<T>
  items: T[]

  def push(x: T)
    @items.push(x)
  end

  def last -> T
    @items[-1]
  end
end

struct Box<T>
  value: T

  def set(x: T)
    @value = x
  end

  def show -> String
    "#{@value}"
  end
end

def fill(s: Stack<String>, n: Int)
  for i in 0...n
    s.push("line #{i}")
  end
end

let s: Stack<String> = Stack.new([])
arena
  s.push("a #{1}")  #! E0302
end
b = Box.new("a")
arena
  b.set("b #{1}")  #! E0301
  t = Box.new("b #{2}")
  t.set("c #{3}")
  print(t.value)
end
fill(s, 3)
print(s.last)
let n: Stack<Int> = Stack.new([])
arena
  n.push(1)
end
c = Box.new([1])
c.show  #! E0213
