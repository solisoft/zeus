# Zeus had `panic(message)` until 0.8.
def half(n: Int) -> Int
  panic("#{n} is odd") if n.odd?  #! E0201`throw \"#{n} is odd\"`

  n / 2
end

panic()  #! E0201
print(half(4))
