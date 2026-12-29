n = 2
for i in 0...n
  n = 10
  print("turn", i)
end

xs = [1, 2]
for x in xs
  xs.push(x * 10) if x < 100
end
print(xs)
ys = xs.map { |x| xs.length }
xs.each { |x| xs.push(0) }
print(ys.length, xs.length)
