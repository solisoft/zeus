xs = [1, 2]

def save(i: Int)
  File.write("#{i}", "b")
end

parallel for i in 0...xs.length
  xs[i] = File.size("a")
  save(i)  #! E0214
  exit(1) if i > 3  #! E0214
  print(input() == nil)  #! E0214 E0214
end
