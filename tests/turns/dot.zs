def dot(a: Int[], b: Int[], start: Int)
  total = start
  try
    for i in 0...a.length
      total += a[i] * b[i]
    end
    print(total)
  catch e
    print(total, e)
  end
end

a = Array.new(64, 2097151)
b = Array.new(64, 2)
dot(a, b, 0)
dot(a, a, 0)
dot(a, b, 11)
dot(a, [2], 0)
a[63] = -9
dot(a, b, 0)
a[63] = 4294967297
dot(a, b, 0)
a[63] = 9223372036854775807
dot(a, b, 0)
b[63] = 1
dot(a, b, 0)
