def half(n: Int) -> Int
  throw "#{n} is odd" if n % 2 == 1

  n / 2
end

for n in [8, 7]
  try
    print(half(n))
  catch e
    print("no: #{e}")
  finally
    print("done with #{n}")
  end
end

# A value, whatever happens.
size = try
  half(5)
catch
  0
end
print(size, half(9) rescue 1)
