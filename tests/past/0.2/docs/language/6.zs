for i in 0..2  # 0, 1, 2
  next if i == 1

  print("i = #{i}")
end

for i in 0...2  # 0, 1
  print(i)
end

for word in ["bolt", "sky"]
  if word.length > 3
    print("long", word)
  elsif word.length == 3
    print("three", word)
  else
    print("short", word)
  end
end

n = 100
while true
  n /= 2
  break if n < 10
end
print(n) unless n == 0
