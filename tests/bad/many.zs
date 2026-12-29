# Every mistake is reported at once, each where it is.
struct Point
  x: Float
  y Float  #! E0101

  def norm -> Float
    (@x * @x + @y * @y.sqrt  #! E0101
  end
end

def one(n: Int) -> Int
  if n > 2
    print("big)  #! E0101
  end
  n + 1
end

def two(xs: Int[], limit) -> Int  #! E0102
  total = 0
  for x in xs  #! E0103
    total += x
  while total >
    total -= 1  #! E0101
  end
  total
end

def three
  a = [1, 2, 3  #! E0101
  b = foo(a,  #! E0101
  raise "no"  #! E0101
  c = 5 $ 6  #! E0101
end

def four(x: Int) -> Int  #! E0103
  if x > 3  #! E0103
    match x
      1 => 2,
      2 = 3,  #! E0101
      _ => 5
    end
  x

def five  #! E0103
  print("five")
