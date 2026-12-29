def fib(n: Int) -> Int
  return n if n < 2

  fib(n - 1) + fib(n - 2)
end

print(fib(40))
