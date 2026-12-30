# With `m` at 1, the second place would be the first one of the next turn.
n = 4
m = 3
let xs: Int[] = Array.new(4 * n * m, 0)
parallel for i in 0...n
  for j in 0...4
    xs[(j * n + i) * m] = 1
    xs[j * n * m + i * m + 1] = 1  #! E0214
  end
end
