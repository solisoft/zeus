def twice(f: Fn() -> Void)
  f()
  f()
end

twice { print("a") }  #! E0101 `()`
