# Names and types that a host has to be careful with, and ways to fail.
extern def sin(x: Float) -> Float
extern def pow(x: Float, y: Float) -> Float

export def curve(x: Float) -> Float
  sin(x) + pow(x, 1.5)
end

export def same(n: Int) -> Int
  n
end

export def after(b: Byte) -> Byte
  ((b.to_i + 1) % 256).to_byte
end

export def opposite(b: Bool) -> Bool
  !b
end

export def hello(name: String) -> String
  "hello #{name}"
end

export def bytes(xs: Byte[]) -> Int
  xs.sum
end

# A word that JavaScript keeps for itself, and so are its parameters.
export def delete(new: Int, class: Int) -> Int
  new * 10 + class
end

export def adds(xs: Int[]) -> Int
  xs[0] = 9
  xs.push(3)
  xs.length
end

export def fails(n: Int) -> Int
  xs = Array.new(n, 1)
  xs[n]
end

export def room(n: Int) -> Int
  Array.new(n, 0).length
end

export def down(n: Int) -> Int
  return 0 if n == 0

  1 + down(n - 1)
end

export def texts(n: Int) -> Int
  return 0 if n == 0

  text = "#{n} #{n * 2} #{n * 3}"
  text.length + texts(n - 1)
end

export def says(text: String)
  print(text)
end

print("names")
