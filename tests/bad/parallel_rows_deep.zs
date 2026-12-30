def f(xs: Int[], n: Int, m: Int, k: Int)
  parallel for i in 0...n
    for a in 0...m
      for b in 0...k
        xs[(i * m + a) * k + b] = 1
      end
    end
  end
  parallel for i in 0...n
    for a in 0...k
      for b in 0...m
        xs[i * m * k + a * k + b] = 1  #! E0214
      end
    end
  end
  parallel for i in 0...n
    for a in 0...m
      for b in 0...k
        xs[i * m * k + a * m + b] = 1  #! E0214
      end
    end
  end
  parallel for i in 0...n
    for a in 0...m
      for b in 0...k
        xs[(i * m + a) * k + b * 2] = 1  #! E0214
      end
    end
  end
  parallel for i in 0...n
    for a in 0...5
      for b in 0...8
        xs[i * 32 + a * 8 + b] = 1  #! E0214
      end
    end
  end
  parallel for i in 0...n
    for a in 0...n / 7
      for b in 0...8
        xs[i * n + a * 8 + b] = 1  #! E0214
      end
    end
  end
  parallel for i in 0...n
    for a in 0...m
      xs[i * m * k + i * k + a] = 1  #! E0214
    end
  end
end

f([0], 1, 1, 1)
