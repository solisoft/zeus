struct P
  name: String?
  age: Int
end
struct Q
  p: P?
end
def f(n: Int?) -> Int
  n  #! E0215
end
def g(n: Int) -> Int
  nil  #! E0215
end
def run(f: Fn(Int) -> Void)
  f(1)
end
let x: Int? = 3
x = nil
print(x + 1)  #! E0215
print(x)  #! E0215
print("#{x}")  #! E0215
print(-x)  #! E0215
if x  #! E0215
  print(1)
end
y = nil  #! E0212
z = [1, nil]  #! E0212
n = 4
print(n == nil)  #! E0215
print(n ?? 3)  #! E0215
p = P.new(name: nil, age: 1)
print(p.name.length)  #! E0215
let w: Int = nil  #! E0215
let q: P? = nil
q.age = 3  #! E0215
print(q.age)  #! E0215
xs = [1]
print(xs[x])  #! E0215
let ys: Int[]? = nil
print(ys[0], ys.length)  #! E0215 E0215
for v in ys  #! E0215
  print(v)
end
print(1 + x ?? 2)  #! E0215
x = 5
while n > 0
  print(x + 1)  #! E0215
  x = nil
  n -= 1
end
x = 5
run() { |_i| x = nil }
print(x + 1)  #! E0215
x = 5
print([1].map { |v| v + x }.sum)
[1].each { |v| x = nil if v == 1 }
print(x + 1)  #! E0215
if x != nil or n == 0
  print(x + 1)  #! E0215
end
if n == 0 and x != nil
  print(x + 1)
else
  print(x + 1)  #! E0215
end
if x == nil
  x = 4
end
print(x + 1)
let r: Q = Q.new
r.p.age = 3  #! E0215
print(r.p.age)  #! E0215
let a: Float? = 1
let b: Int? = 2.5  #! E0202 `2.5.to_i`
a = x
