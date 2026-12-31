def noisy(x: Int) -> Int
  print(x)
  x
end

extern def raw_c(x: Float) -> Float

pure def bad_print(x: Int) -> Int  #! E0218
  print(x)
  x
end

pure def bad_transitive(x: Int) -> Int  #! E0218
  noisy(x)
end

pure def bad_calls_c(x: Float) -> Float  #! E0218
  raw_c(x)
end

pure def bad_read -> String  #! E0218
  File.read("missing.txt")
end

pure def bad_write  #! E0218
  File.write("out.txt", "hi")
end

pure def bad_rand -> Float  #! E0218
  Math.random
end

pure def bad_clock -> Float  #! E0218
  clock()
end

pure def bad_mutate(xs: Int[])
  xs[0] = 0  #! E0218
end

pure def bad_lost(xs: Int[]) -> Int[][]
  [xs]  #! E0218
end

struct Box
  n: Int

  pure def bump  #! E0218
    @n += 1
  end
end

pure def bad_generic<T>(x: T) -> T  #! E0218
  print(x)
  x
end

bad_generic(1)
bad_generic("hi")
