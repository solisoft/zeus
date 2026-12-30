# A row used from some place on: the place has to be the same for all the turns.
def fill(xs: Int[], starts: Int[], wide: Int, from: Int, count: Int)
  parallel for i in 0...4
    for j in 0...count
      xs[i * wide + from + j] = i
    end
  end
  parallel for i in 0...4
    for j in 0...count
      xs[i * wide + starts[i] + j] = i  #! E0214
    end
  end
  parallel for i in 0...4
    for j in 0...count
      xs[i * wide + from - j] = i  #! E0214
    end
  end
  parallel for i in 0...4
    for j in 0...count
      for k in 0..wide
        xs[(i * count + from + j) * wide + k] = i  #! E0214
      end
    end
  end
end
