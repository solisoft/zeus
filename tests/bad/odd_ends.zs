# What follows an `end` or an `else` is on its own line.
def f(n: Int) -> Int
  n + 1
end print(f(1))  #! E0101
unless f(1) == 2
  print(1)
elsif f(1) == 3  #! E0101
  print(2)
end
if f(1) == 2
  print(3)
else print(4)  #! E0101
end
struct Point
  x: Int
end p = 1  #! E0101
