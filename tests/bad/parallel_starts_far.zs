n = 5
s = 2
let xs: Int[] = Array.new(60, 0)
parallel for i in 0...n
  xs[s - i] = 1  #! E0214
end
parallel for i in 0...n
  xs[xs[0] + i] = 1  #! E0214
end
parallel for i in 0...n
  xs[s + i / 2] = 1  #! E0214
end
parallel for i in 0...n
  xs[i % 3 + i] = 2  #! E0214
end
parallel for i in 0...n
  for j in 0..3
    xs[s + i * 3 + j] = 2  #! E0214
  end
end
