# fails: index 4 is out of bounds (length 4) at 5:12
v = Floatx4.new(1, 2, 3, 4)
sum = 0.0
for i in 0..4
  sum += v[i]
end
print(sum)
