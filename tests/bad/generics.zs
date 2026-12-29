struct Item
  n: Int
end

def largest<T>(xs: T[]) -> T
  best = xs[0]
  for x in xs
    best = x if x > best
  end
  best
end

def through<T>(xs: T[]) -> T
  largest(xs)
end

def same<T>(a: T, b: T) -> Bool
  a == b
end

# Wrong for every type: no call is needed to say so.
def never<T>(xs: T[]) -> T
  print(cuont)  #! E0201
  print(xs.lenght)  #! E0204 `length`
  print(xs)  #! E0202
  xs[0]
end

# Not wrong before a call says so.
def maybe<T>(xs: T[]) -> Int
  s = xs.sum + xs[0].size
  let k: Int[] = xs
  k[0] + s
end

def lost<T>(n: Int) -> T[]  #! E0213
  []
end

def small<t>(n: t) -> t  #! E0207
  n
end

def taken<Item>(n: Item) -> Item  #! E0207
  n
end

def twice<T, T>(n: T) -> T  #! E0207
  n
end

export def crosses<T>(n: T) -> T  #! E0211
  n
end

def grows<T>(x: T, n: Int) -> Int  #! E0213
  return n if n > 5

  grows([x], n + 1)
end

def made<T, U>(xs: T[], f: Fn(T) -> U[]) -> U[]
  f(xs[0])
end

def from_block<T>(n: Int, f: Fn(T) -> Int) -> Int
  n
end

def keep<T>(xs: T[], x: T)
  xs.push(x)
end

items = [Item.new(1)]
print(largest(items).n)  #! E0213
print(through([[1]]).length)  #! E0213
print(same(1, "a"))  #! E0202
print(largest(5))  #! E0202
print(largest([]))  #! E0212
print(largest([1], 2))  #! E0203
print(made([1]) { |x| x })  #! E0202
print(from_block(1) { |x| 1 })  #! E0213
print(grows(1, 0))
xs = [1]
keep(xs, 2)
words = ["a"]
keep(words, "b")
arena
  keep(words, "c")  #! E0302
end
