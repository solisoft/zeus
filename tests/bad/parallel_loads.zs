let xs: Float[] = Array.new(64, 0)
let ys: Float[] = Array.new(64, 0)
parallel for i in 0...4
  xs.store(i * 4, xs.load(i * 8))  #! E0214
  ys.store(i * 4, ys.load(i * 4 + 1))  #! E0214
end
