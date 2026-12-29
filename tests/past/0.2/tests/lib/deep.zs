# A recursion as deep as its argument, for the stack of whoever calls it.
export def down(n: Int) -> Int
  return 0 if n == 0

  1 + down(n - 1)
end
