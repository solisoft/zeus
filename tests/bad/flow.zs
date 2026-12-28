def sign(n: Int) -> Int  #! E0205
  if n > 0
    1
  elsif n < 0
    -1
  end
end

def add(a: Int, b: Int)
  a + b  #! E0208
end

break  #! E0206
x = add(1, 2)  #! E0202
