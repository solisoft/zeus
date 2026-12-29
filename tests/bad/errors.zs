def half(n: Int) -> Int
  throw "odd" if n % 2 == 1

  n / 2
end

def cleaned(n: Int) -> Int
  for i in 0...n
    try
      print(half(i))
    finally
      return i  #! E0206
    end
    try
      print(half(i))
    finally
      next if i == 3  #! E0206
      for j in 0...i
        break if j == 2
      end
    end
  end
  n
end

def gives(n: Int) -> Int
  try
    half(n)
  catch e
    print(e)  #! E0202
  end
end

def may_end(n: Int) -> Int  #! E0205
  try
    return half(n)
  catch
    n += 1
  end
end

w = try  #! E0205
  half(3)
catch
  x0 = 3
end
throw 3  #! E0202
half(3) rescue 0  #! E0208
x = half(3) rescue "none"  #! E0202
y = try
  half(3)
finally
  print("end")
end
z = try
  1
catch e
  e  #! E0202
end
name = "a"
arena
  try
    print(half(3))
  catch e
    name = e  #! E0301
  end
end
print(e)  #! E0201
let word: String? = "a"
try
  print(word.length)
  word = nil
  print(half(3))
catch
  print(word.length)  #! E0215
end
print(word.length)  #! E0215
word = "b"
try
  print(half(3))
finally
  word = nil
end
print(word.length)  #! E0215
parallel for i in 0...9
  try
    break if i == 4  #! E0206
  catch
    next
  end
end
