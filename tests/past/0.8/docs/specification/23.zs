def f(n: Int) -> Int
  try
    return 1 if n == 0

    throw "no"
  catch e
    return 2
  finally
    print("finally")
  end
end

print(f(0), f(1))
print([1][3] rescue 9, {"a": 1}["b"] rescue 8)
