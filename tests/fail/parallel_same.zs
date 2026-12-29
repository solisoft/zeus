# fails: `to` and `from` are the same array: a turn would read what another one writes at 3:3
def shift(to: Int[], from: Int[])
  parallel for i in 1...to.length
    to[i] = from[i - 1]
  end
end

xs = [1, 2, 3]
shift([0, 0, 0], xs)
shift(xs, xs)
