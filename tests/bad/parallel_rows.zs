n = 4
let xs: Int[] = Array.new(n * n, 0)
let ys: Int[] = Array.new(n * n, 0)
parallel for i in 0...n
  for j in 0...n
    xs[i * n + j] = 1
    ys[i * n + j] = xs[j * n + i]  #! E0214
  end
end
parallel for i in 0...n
  for j in 0...n
    xs[i * n + j] = xs[i]  #! E0214
  end
end
parallel for i in 0...n
  for j in 0...3
    xs[i * 3 + j] = 1
  end
  for j in 0...n
    xs[i * n + j] = 1  #! E0214
  end
end
parallel for i in 0...n
  for j in 0...n
    xs[j * n + i] = xs[i * n + j]  #! E0214
  end
end
k = 3
parallel for i in 0...n
  for j in 0...k
    xs[i * k + j] = 1
    k = 2  #! E0214
  end
end
