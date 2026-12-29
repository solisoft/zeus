# fails: index 2 is out of bounds (length 2) at 7:24
def twice(f: Fn(Int) -> Int) -> Int
  f(1) + f(2)
end

xs = [1, 2]
print(twice() { |n| xs[n] })
