def go(n: Int, f: Fn(Int) -> Int) -> Int
  g = f  #! E0202
  f = f  #! E0207
  print(f)  #! E0202
  f(1, 2)  #! E0203
  f("a") + n  #! E0202
end

def kept(n: Int) -> Fn(Int) -> Int  #! E0201
  n
end

struct Holder
  f: Fn(Int) -> Int  #! E0201
end

export def cross(f: Fn(Int) -> Int) -> Int  #! E0211
  f(1)
end

export def odd?(n: Int) -> Bool  #! E0207
  n % 2 == 1
end

def two(a: Int, b: Int) -> Int
  a + b
end

def early(xs: Int[]) -> Int[]
  xs.map do |x|
    return xs if x > 1  #! E0206
    x
  end
end

xs = [1, 2, 3]
a = xs.map { |x| print(x) }  #! E0202
a = xs.map { |x| }  #! E0205
a = xs.map do |x|  #! E0205
  if x > 1
    x
  end
end
a = xs.map do |x|
  next if x > 1  #! E0206
  x
end
a = xs.map { |x, y| x }  #! E0203
a = xs.map  #! E0203
a = xs.filter { |x| x }  #! E0202
a = xs.filter(nope)  #! E0201
a = xs.sort_by { |x| [x] }  #! E0202
b = [[1]].sort  #! E0202
c = xs.reduce(0) { |a, x| a + x }  #! E0203
c = xs.reduce(fn(a, x) "a", 0)  #! E0202
c = xs.any { |x| x > 1 }  #! E0204 `any?`
c = xs.each { |x| x }  #! E0202
xs.each { |x| x = 1 }  #! E0207
xs.each_with_index { |x| print(x) }  #! E0203
xs.map { |x| x }  #! E0208
h = fn(x) x + 1  #! E0203
print(go(1) { |x| "a" })  #! E0202
print(go(1) { |x, y| 1 })  #! E0203
print(go(1, two))  #! E0203
print(xs.length { |x| x })  #! E0203
