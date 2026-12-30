n = 4
m = 3
let xs: Int[] = Array.new(n * n, 0)
parallel for i in 0..n
  for j in 0...n
    xs[j * n + i] = 1  #! E0214
  end
end
parallel for i in 1...n
  for j in 0...n
    xs[j * n + i] = 1
  end
end
parallel for i in 0...n
  for j in 0...n
    xs[j * m + i] = 1  #! E0214
  end
end
parallel for i in 0...n
  for j in 0...n
    xs[j * n + i / 2] = 1  #! E0214
  end
end
parallel for i in 0...n
  for j in 0...n
    xs[j * n + 2 * i] = 1  #! E0214
  end
end
parallel for i in 0...n
  for j in 0...n
    xs[j + i] = 1  #! E0214
  end
end
