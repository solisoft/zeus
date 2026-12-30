# Several columns side by side for each turn: `m` elements in each of the `n`
# places of a row.
n = 4
m = 3
other = 2
let xs: Int[] = Array.new(4 * n * m * 3, 0)
parallel for i in 0...n
  for j in 0...4
    for k in 0...m
      xs[(j * n + i) * m + k] = 1
    end
  end
end
parallel for i in 0..n
  for j in 0...4
    for k in 0...m
      xs[(j * n + i) * m + k] = 1  #! E0214
    end
  end
end
parallel for i in 0...n
  for j in 0...4
    for k in 0..m
      xs[(j * n + i) * m + k] = 1  #! E0214
    end
  end
end
parallel for i in 0...n
  for j in 0...4
    for k in 0...m
      xs[(j * other + i) * m + k] = 1  #! E0214
    end
  end
end
parallel for i in 0...n
  for j in 0...4
    for k in 0...m
      xs[(j * n + i) * other + k] = 1  #! E0214
    end
  end
end
parallel for i in 0...n
  for j in 0...4
    for k in 0...m
      xs[(j * n + i * 2) * m + k] = 1  #! E0214
    end
  end
end
parallel for i in 0...n
  for j in 0...4
    for k in 0...m
      xs[j * n + i * m + k] = 1  #! E0214
    end
  end
end
