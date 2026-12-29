# `try`, `catch`, `finally`, `throw` and `rescue`: the same in both languages.

def half(n: Int) -> Int
  throw "#{n} is odd" if n % 2 == 1

  n / 2
end

try
  print(half(8))
  print(half(7))
  print("never")
catch e
  print("caught", e)
finally
  print("always")
end

# As a value.
a = try
  half(5)
catch e
  print(e)
  0
end
b = try
  half(10)
catch
  0
finally
  print("both ways")
end
print(a, b)

# `rescue` comes last, so it covers the whole line.
c = 1 + half(3) rescue 50
print(c, 1 + half(4) rescue 50, half(1) rescue half(3) rescue 7)
half(9) rescue nil
half(9) rescue print("nothing to do")

# The last value of a function.
def size(n: Int) -> String
  try
    "half is #{half(n)}"
  catch e
    "no half: #{e}"
  end
end

print(size(6), size(3))

# A `return`, a `break` and a `next` go through the `finally`.
def find(xs: Int[], wanted: Int) -> Int
  for x in xs
    try
      next if x < 0
      break if x > 100
      return half(x) if x == wanted
    catch e
      print("skip", e)
    finally
      print("saw", x)
    end
  end
  -1
end

print(find([1, -4, 3, 6, 8], 6))
print(find([1, 101, 2], 2))
print(find([1, 5, 2], 5))

# An error in the `catch`, and one thrown again.
def layers(depth: Int) -> String
  text = ""
  try
    try
      text += "a"
      throw "one" if depth > 0
      text += "b"
    catch e
      text += "c"
      throw e + " two" if depth > 1
      text += "d"
    finally
      text += "e"
    end
    text += "f"
  catch e
    text += "[#{e}]"
  end
  text
end

print(layers(0), layers(1), layers(2))

# Without a `catch`, the error goes on.
try
  try
    half(11)
  finally
    print("first")
  end
catch e
  print("then", e)
end

# What was done stays done.
let seen: Int[] = []
total = 0
[4, 5, 6].each do |x|
  try
    seen.push(x)
    total += half(x)
  catch e
    total += 100
  end
end
print(seen.length, total)
print([1, 2, 3, 4].map { |x| half(x) rescue 0 }.sum)
