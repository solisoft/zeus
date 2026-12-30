# A start that is not the same for all the turns, or for all the places.
n = 5
s = 2
t = 3
let xs: Int[] = Array.new(60, 0)
parallel for i in 0...n
  xs[s + i] = xs[t + i]  #! E0214
end
parallel for i in 0...n
  xs[s + i - t] = xs[i]  #! E0214
end
parallel for i in 0...n
  xs[i + 1] = xs[i]  #! E0214
end
parallel for i in 0...n
  s = i  #! E0214
  xs[s + i] = 1
end
parallel for i in 0...n
  xs[t + i] = 1
  xs[t] = 2  #! E0214
end
parallel for i in 0...n
  for j in 0...3
    xs[t + i * 3 + j + 1] = 1
    xs[t + i * 3] = 2  #! E0214
  end
end
