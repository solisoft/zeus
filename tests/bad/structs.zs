struct Node  #! E0209
  value: Int
  next: Node
end

struct P
  x: Float
end

p = P.new(1.0, 2.0)  #! E0203
q = P.new()  #! E0203
print(p.z, q.x)  #! E0204
