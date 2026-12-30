let xs: Float[] = Array.new(64, 0)
let ys: Float[] = Array.new(64, 0)
let zs: Float[] = Array.new(64, 0)
ones = Floatx4.new(1)
parallel for i in 0...4
  xs.store(i * 2, ones)  #! E0214
  ys.store(i * 3 + 5, ones)  #! E0214
  for k in 0...4
    zs.store(i * 12 + k * 4, ones)  #! E0214
  end
end
