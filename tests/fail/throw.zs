# fails: 3 is odd at 10:3
def half(n: Int) -> Int
  try
    print("a try that is over")
  catch
    print("no")
  end
  # The error keeps its place through a `finally`, and has another one when it
  # is thrown again.
  throw "#{n} is odd" if n % 2 == 1

  n / 2
end

print(half(4))
try
  try
    print(half(3))
  finally
    print("cleaned")
    print(half(5)) rescue print("this one is caught")
  end
finally
  print("and again")
end
