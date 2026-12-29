# A block and a match can hold a `return` alone.
def show(n: Int)
  match n
    3 => return,
    _ => print(n),
  end
  print("shown")
end

show(3)
show(4)
