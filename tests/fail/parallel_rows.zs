# fails: `ys` and `xs` are the same array: a turn would read what another one writes at 3:3
def shift(xs: Float[], ys: Float[], n: Int)
  parallel for i in 0...n
    for j in 0...n
      ys[i * n + j] = xs[j]
    end
  end
end

xs = Array.new(9, 0.0)
shift(xs, xs, 3)
