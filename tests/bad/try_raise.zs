def half(n: Int) -> Int
  raise "odd" if n % 2 == 1  #! E0101 `throw`

  n / 2
end
