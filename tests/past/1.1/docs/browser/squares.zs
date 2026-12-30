export def squares(n: Int) -> Int[]
  out = Array.new(n, 0)
  parallel for i in 0...n
    out[i] = i * i
  end
  out
end
