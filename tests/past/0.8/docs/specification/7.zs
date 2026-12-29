struct Box
  size: Int
  items: Int[]
end

a = Box.new(1, [1])
b = a
b.size = 2
b.items.push(5)
print(a, b)
