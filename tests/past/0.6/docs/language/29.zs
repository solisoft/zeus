struct Stack<T>
  items: T[]

  def push(x: T)
    @items.push(x)
  end

  def pop -> T?
    if @items.empty?
      nil
    else
      @items.pop
    end
  end
end

enum Result<T>
  Ok(value: T)
  Failed(why: String)
end

def parse(text: String) -> Result<Int>
  try
    Result.Ok(int(text))
  catch e
    Result.Failed("#{text} is not a number")
  end
end

numbers = Stack.new([1, 2])
numbers.push(3)
print(numbers.pop ?? 0, numbers.items.length)

let names: Stack<String> = Stack.new([])
names.push("Ada")
print(names.items.join(", "))

for text in ["12", "pear"]
  match parse(text)
    Result.Ok(n) => print(n * 2)
    Result.Failed(why) => print(why)
  end
end
