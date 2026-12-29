# Rows of different sizes, one element too many, and one before the row.
n = 4
let xs: Int[] = Array.new(n * n, 0)
let ys: Int[] = Array.new(n * n, 0)
let zs: Int[] = Array.new(n * n, 0)
parallel for i in 0...n
  m = n + i
  for j in 0...m
    xs[i * m + j] = 1  #! E0214
  end
  for j in 0..n
    ys[i * n + j] = 1  #! E0214
  end
  for j in -1...n
    zs[i * n + j] = 1  #! E0214
  end
end
